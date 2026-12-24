"""Materialize the validated Nix configuration in an Android source tree."""

import json
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageOps


def substitute(path, replacements):
    text = path.read_text(encoding="utf-8")
    for placeholder, value in replacements.items():
        if placeholder not in text:
            raise ValueError(f"{path} has no placeholder {placeholder}")
        text = text.replace(placeholder, str(value))
    path.write_text(text, encoding="utf-8")


def launcher_icons(resources, source, invert):
    with Image.open(source) as image:
        icon = image.convert("RGBA")
    if invert:
        inverted = ImageOps.invert(icon.convert("RGB"))
        inverted.putalpha(icon.getchannel("A"))
        icon = inverted
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        tile = ImageOps.fit(icon, (size, size), Image.Resampling.LANCZOS)
        for name in ("ic_launcher.png", "ic_launcher_round.png"):
            tile.save(resources / f"mipmap-{density}" / name)

    foreground = Image.new("RGBA", (432, 432))
    foreground.alpha_composite(ImageOps.fit(icon, (256, 256), Image.Resampling.LANCZOS), (88, 88))
    foreground.save(resources / "drawable" / "sole_launcher_foreground.png")
    for resource in (resources / "mipmap-anydpi-v26").glob("ic_launcher*.xml"):
        substitute(resource, {"@drawable/ic_foreground_nix": "@drawable/sole_launcher_foreground"})


def main():
    settings_path, icon_path, font_path = sys.argv[1:]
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
               {"SOLE_FONT_SIZE": config["fontSize"]})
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
    launcher_icons(resources, icon_path, config["invertIcon"])

    colors = "".join(f"{name}={value}\n" for name, value in sorted(config["colors"].items()))
    (assets / "sole-colors.properties").write_text(colors, encoding="ascii")
    if font_path:
        shutil.copyfile(font_path, assets / "sole-font.ttf")
    typeface = ('Typeface.createFromAsset(mActivity.getAssets(), "sole-font.ttf")'
                if font_path else "Typeface.MONOSPACE")
    substitute(app / "java/com/termux/app/terminal/TermuxTerminalSessionActivityClient.java",
               {"SOLE_DEFAULT_TYPEFACE": typeface})


if __name__ == "__main__":
    main()
