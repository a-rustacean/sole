package sole.morphe;

import app.morphe.patcher.InstructionFilterKt;
import app.morphe.patcher.InstructionLocation.MatchAfterAnywhere;
import app.morphe.patcher.StringComparisonType;
import app.morphe.patcher.StringFilter;
import app.morphe.patcher.patch.Patch;
import app.morphe.patcher.patch.PatchFunctionsKt;
import app.morphe.patcher.patch.PatchKt;
import app.morphe.patcher.xml.XmlElement;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import kotlin.Unit;

public final class SoleClone {
    private static final Set<String> PERMISSION_DECLARATIONS =
        Set.of("permission", "permission-group", "permission-tree");
    private static final Set<String> PERMISSION_REFERENCES =
        Set.of("android:permission", "android:readPermission", "android:writePermission",
               "android:permissionGroup");

    public static final Patch PATCH = PatchKt.patch(
        "Sole clone", "Assign a separate package ID, permissions, and provider authorities.", false,
        builder -> {
            builder.finalize(() -> {
                rename();
                return Unit.INSTANCE;
            });
            return Unit.INSTANCE;
        });

    private SoleClone() {}

    private static void rename() {
        var original = PatchFunctionsKt.getPackageMetadata().getPackageName();
        var target = Objects.requireNonNull(System.getenv("SOLE_CLONE_PACKAGE_ID"), "Missing clone package ID");
        if (target.equals(original) || !target.matches("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+")) {
            throw new IllegalArgumentException("Invalid clone package ID: " + target);
        }

        Map<String, String> permissions = new LinkedHashMap<>();
        Map<String, String> authorities = new LinkedHashMap<>();
        try (var manifest = PatchFunctionsKt.resourceXml("AndroidManifest.xml", true, null)) {
            var root = manifest.getRoot();
            if (!original.equals(root.attribute("package"))) {
                throw new IllegalStateException("Another patch already changed the Android package ID");
            }
            for (var element : root.getChildren()) {
                if (PERMISSION_DECLARATIONS.contains(element.getTag())) {
                    var permission = element.attribute("android:name");
                    permissions.put(permission, renamed(permission, original, target));
                }
                if (element.getTag().equals("application")) {
                    for (var provider : element.children("provider")) {
                        var declared = provider.attribute("android:authorities");
                        for (var authority : declared.split(";")) {
                            authorities.put(authority, renamed(authority, original, target));
                        }
                    }
                }
            }
            root.setAttribute("package", target);
            manifest.elements(null).iterator().forEachRemaining(element ->
                updateAttributes(element, permissions, authorities));
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }

        Map<String, String> names = new LinkedHashMap<>(permissions);
        names.putAll(authorities);
        var matching = Stream.concat(
            names.keySet().stream().map(name ->
                InstructionFilterKt.string(name, StringComparisonType.EQUALS, new MatchAfterAnywhere())),
            authorities.keySet().stream().map(authority ->
                InstructionFilterKt.string("content://" + authority, StringComparisonType.STARTS_WITH,
                                           new MatchAfterAnywhere()))
        ).toList();
        if (!matching.isEmpty()) {
            PatchFunctionsKt.replaceStrings(matching.toArray(StringFilter[]::new), (method, index, value) -> {
                var replacement = names.get(value);
                if (replacement != null || !value.startsWith("content://")) {
                    return replacement;
                }
                var uri = value.substring("content://".length());
                var authority = uri.split("[/?#]", 2)[0];
                var renamed = authorities.get(authority);
                return renamed == null ? null : "content://" + renamed + uri.substring(authority.length());
            });
        }
    }

    private static String renamed(String name, String original, String target) {
        if (name == null || name.isEmpty() || name.startsWith("@")) {
            throw new IllegalArgumentException("Expected a literal custom permission or provider authority: " + name);
        }
        if (name.startsWith(original + ".")) {
            return target + name.substring(original.length());
        }
        return target + (name.startsWith(".") ? "" : ".") + name;
    }

    private static void updateAttributes(XmlElement element, Map<String, String> permissions,
                                         Map<String, String> authorities) {
        for (var attribute : element.getAttributeNames()) {
            var value = element.attribute(attribute);
            var replacement = value;
            if (PERMISSION_REFERENCES.contains(attribute)
                || attribute.equals("android:name")
                    && (PERMISSION_DECLARATIONS.contains(element.getTag())
                        || element.getTag().startsWith("uses-permission"))) {
                replacement = permissions.getOrDefault(value, value);
            } else if (attribute.equals("android:authorities")) {
                replacement = Stream.of(value.split(";"))
                    .map(authority -> authorities.getOrDefault(authority, authority))
                    .collect(Collectors.joining(";"));
            }
            if (!Objects.equals(value, replacement)) {
                element.setAttribute(attribute, replacement);
            }
        }
    }
}
