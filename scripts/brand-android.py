"""Materialize the validated Nix configuration in an Android source tree."""

import json
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageFont, ImageOps


def substitute(path, replacements):
    text = path.read_text(encoding="utf-8")
    for placeholder, value in replacements.items():
        if placeholder not in text:
            raise ValueError(f"{path} has no placeholder {placeholder}")
        text = text.replace(placeholder, str(value))
    path.write_text(text, encoding="utf-8")


def launcher_icons(resources, source):
    with Image.open(source) as image:
        icon = image.convert("RGBA")
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        tile = ImageOps.fit(icon, (size, size), Image.Resampling.LANCZOS)
        for name in ("ic_launcher.png", "ic_launcher_round.png"):
            tile.save(resources / f"mipmap-{density}" / name)

    foreground = Image.new("RGBA", (432, 432))
    foreground.alpha_composite(ImageOps.fit(icon, (256, 256), Image.Resampling.LANCZOS), (88, 88))
    foreground.save(resources / "drawable" / "sole_launcher_foreground.png")
    for resource in (resources / "mipmap-anydpi-v26").glob("ic_launcher*.xml"):
        substitute(resource, {"@drawable/ic_foreground_nix": "@drawable/sole_launcher_foreground"})


def select_font(package, name, style):
    root = package / "share" / "fonts"
    if not root.is_dir():
        root = package

    def normalized(value):
        return value.strip().casefold() if value is not None else None

    name, style = normalized(name), normalized(style)
    filename_matches, family_matches = [], []
    for file in sorted(root.rglob("*")):
        if file.suffix.lower() not in {".ttf", ".otf"} or not file.is_file():
            continue
        if name is not None and style is None and name in {normalized(file.name), normalized(file.stem)}:
            filename_matches.append(file)
            continue
        family, face_style = ImageFont.truetype(str(file), size=12).getname()
        if style is not None and normalized(face_style) != style:
            continue
        if name in {normalized(file.name), normalized(file.stem)}:
            filename_matches.append(file)
        elif name is None or name in {normalized(family), normalized(f"{family} {face_style}")}:
            family_matches.append(file)

    matches = filename_matches or family_matches
    if len(matches) != 1:
        candidates = ", ".join(file.stem for file in matches)
        if candidates:
            raise ValueError(f"Multiple fonts match in {package}: {candidates}. Set appearance.font.name to a filename stem.")
        raise ValueError(f"No font matches in {package}. Check appearance.font.name and appearance.font.style.")
    return matches[0]


def main():
    settings_path, icon_path, font_package = sys.argv[1:]

    config = json.loads(Path(settings_path).read_text())
    app = Path("app/src/main")
    shared = Path("termux-shared/src/main/java/com/termux/shared/termux")
    resources = app / "res"
    assets = app / "assets"
    assets.mkdir(exist_ok=True)

    java_label = json.dumps(config["name"], ensure_ascii=False)[1:-1]
    gradle_label = java_label.replace("$", r"\$")
    # AAPT receives a quoted string. Escape Android string metacharacters first.
    resource_label = '"' + config["name"].replace("\\", "\\\\").replace('"', r'\"') + '"'
    # The Gradle placeholder and the XML entity are parsed by different tools.
    xml_entity = (resource_label.replace("&", "&amp;").replace("<", "&lt;")
                  .replace(">", "&gt;").replace('"', "&quot;").replace("%", "&#37;"))
    substitute(Path("app/build.gradle"), {
        "SOLE_APPLICATION_ID": config["applicationId"],
        "SOLE_GRADLE_APP_NAME": gradle_label,
        "SOLE_VERSION_CODE": config["versionCode"],
        "SOLE_VERSION_NAME": config["versionName"],
        "SOLE_ABI": config["abi"],
    })
    substitute(shared / "TermuxConstants.java", {
        "SOLE_JAVA_APP_NAME": java_label,
        "SOLE_APPLICATION_ID": config["applicationId"],
    })
    substitute(resources / "values" / "strings.xml", {"SOLE_XML_APP_NAME": xml_entity})
    substitute(resources / "xml" / "shortcuts.xml", {"com.termux.nix": config["applicationId"]})
    substitute(shared / "settings/preferences/TermuxAppSharedPreferences.java",
               {"SOLE_FONT_SIZE": config["font"]["size"]})
    night_mode = {"system": "SYSTEM", "dark": "TRUE", "light": "FALSE"}[config["theme"]]
    substitute(shared / "settings/properties/TermuxPropertyConstants.java",
               {"IVALUE_NIGHT_MODE_SOLE_THEME": f"IVALUE_NIGHT_MODE_{night_mode}"})

    for folder in ("values", "values-night"):
        themes = resources / folder / "themes.xml"
        substitute(themes, {
            '<item name="colorPrimary">@color/black</item>':
                f'<item name="colorPrimary">@color/black</item>\n'
                f'        <item name="colorAccent">{config["accent"]}</item>',
            '<item name="android:windowBackground">@color/black</item>':
                f'<item name="android:windowBackground">{config["colors"].get("background", "#111111")}</item>',
        })
    substitute(resources / "values" / "styles.xml", {"#212121": config["accent"]})
    launcher_icons(resources, icon_path)

    colors = "".join(f"{name}={value}\n" for name, value in sorted(config["colors"].items()))
    (assets / "sole-colors.properties").write_text(colors, encoding="ascii")
    typeface = "Typeface.MONOSPACE"
    if font_package:
        font = select_font(Path(font_package), config["font"]["name"], config["font"]["style"])
        asset_name = f"sole-font{font.suffix.lower()}"
        shutil.copyfile(font, assets / asset_name)
        typeface = f'Typeface.createFromAsset(mActivity.getAssets(), "{asset_name}")'
    substitute(app / "java/com/termux/app/terminal/TermuxTerminalSessionActivityClient.java",
               {"SOLE_DEFAULT_TYPEFACE": typeface})


if __name__ == "__main__":
    main()
