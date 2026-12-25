"""Resolve declared Morphe inputs and write a lockfile for Nix."""

import argparse
import hashlib
import http.client
import http.cookiejar
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
import zipfile
from html.parser import HTMLParser
from pathlib import Path


def https_url(value):
    url = urllib.parse.urlsplit(value)
    if url.scheme != "https" or not url.hostname or url.username or url.password:
        raise ValueError(f"Expected an HTTPS URL without embedded credentials: {value}")
    return value


def sha256(value):
    if not isinstance(value, str) or not re.fullmatch("[a-fA-F0-9]{64}", value):
        raise ValueError("Expected a SHA-256 hash with 64 hexadecimal characters")
    return value.lower()


class HTTPSRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, msg, headers, newurl):
        https_url(newurl)
        return super().redirect_request(request, fp, code, msg, headers, newurl)


def fetch(url, opener=None, referer=None):
    headers = {"User-Agent": "sole-downloader/1"}
    if referer is not None:
        headers["Referer"] = referer
    request = urllib.request.Request(https_url(url), headers=headers)
    return (opener or urllib.request.build_opener(HTTPSRedirect())).open(request, timeout=60)


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.hrefs = []

    def handle_starttag(self, tag, attrs):
        if tag == "a" and (href := dict(attrs).get("href")):
            self.hrefs.append(href)


def apkmirror_link(response, expected_path):
    current = response.geturl()
    if urllib.parse.urlsplit(current).hostname not in {"apkmirror.com", "www.apkmirror.com"}:
        raise ValueError("APKMirror download page redirected away from APKMirror")
    links = Links()
    links.feed(response.read(4 * 1024 * 1024).decode("utf-8", errors="replace"))
    for href in links.hrefs:
        candidate = urllib.parse.urlsplit(urllib.parse.urljoin(current, href))
        if (candidate.scheme == "https" and candidate.netloc == urllib.parse.urlsplit(current).netloc
                and candidate.path == expected_path and candidate.query):
            return candidate.geturl()
    raise ValueError("APKMirror did not expose the expected download link")


def download_apkmirror(page, destination):
    parsed = urllib.parse.urlsplit(page)
    if parsed.hostname not in {"apkmirror.com", "www.apkmirror.com"} or not parsed.path.endswith("-android-apk-download/"):
        raise ValueError("An APKMirror source requires an APK variant listing URL")
    opener = urllib.request.build_opener(
        HTTPSRedirect(), urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())
    )
    with fetch(page, opener) as response:
        confirmation = apkmirror_link(response, parsed.path + "download/")
    with fetch(confirmation, opener, referer=page) as response:
        download = apkmirror_link(response, "/wp-content/themes/APKMirror/download.php")
    with fetch(download, opener, referer=confirmation) as response, destination.open("wb") as output:
        shutil.copyfileobj(response, output)


def download_apkpure(page, destination, entry):
    hosts = {"apkpure.net", "www.apkpure.net", "apkpure.com", "www.apkpure.com"}
    download_hosts = {"d.apkpure.net", "d.apkpure.com"}
    package = entry["package"]
    code = str(entry["versionCode"])
    suffix = f"/{package}/download/{entry['version']}"
    with fetch(page) as response:
        current = urllib.parse.urlsplit(response.geturl())
        if current.hostname not in hosts or not current.path.rstrip("/").endswith(suffix):
            raise ValueError("APKPure did not serve the exact version page")
        links = Links()
        links.feed(response.read(4 * 1024 * 1024).decode("utf-8", errors="replace"))
    for href in links.hrefs:
        candidate = urllib.parse.urlsplit(urllib.parse.urljoin(current.geturl(), href))
        if (candidate.scheme == "https" and candidate.netloc in download_hosts
                and candidate.path == f"/b/APK/{package}"
                and urllib.parse.parse_qs(candidate.query).get("versionCode") == [code]):
            with fetch(candidate.geturl(), referer=current.geturl()) as response, destination.open("wb") as output:
                shutil.copyfileobj(response, output)
            return
    raise ValueError(f"APKPure lists no standalone APK for build {code}")


def fetch_apk(key, entry, destination, providers, args, checked, private_url=None):
    errors = []
    expected = entry["sha256"]
    if private_url is not None:
        try:
            with fetch(private_url) as response, destination.open("wb") as output:
                shutil.copyfileobj(response, output)
            return verify_file(destination, expected, "apk", entry)
        except (OSError, ValueError, http.client.HTTPException, zipfile.BadZipFile):
            errors.append("configured HTTPS override: download or verification failed")
    for source in providers:
        kind = source["type"]
        try:
            page = https_url(source["page"])
            if kind == "apkmirror":
                download_apkmirror(page, destination)
            elif kind == "apkpure":
                download_apkpure(page, destination, entry)
            else:
                raise ValueError(f"unsupported APK provider {kind}")
            result = verify_file(destination, expected, "apk", entry)
        except (OSError, ValueError, http.client.HTTPException, zipfile.BadZipFile) as error:
            errors.append(f"{kind}: {error}")
        else:
            print(f"{key}: verified APK from {kind}", file=sys.stderr)
            return result
    if args.browser and (page := entry.get("page")):
        print(f"{key}: waiting for the exact APK in {args.inbox}", file=sys.stderr)
        if not webbrowser.open(https_url(page)):
            print(f"Open {page}", file=sys.stderr)
        deadline = time.monotonic() + args.wait
        while time.monotonic() < deadline:
            if local := find_inbox(args.inbox, "apk", expected, checked):
                shutil.copyfile(local, destination)
                return verify_file(destination, expected, "apk", entry)
            time.sleep(2)
    reason = "; ".join(errors) or "no automatic source configured"
    raise ValueError(f"{key}: {reason}. Use --browser or import the locked APK with --file {key}=PATH.")


def find_inbox(inbox, kind, expected, checked):
    if inbox is None:
        return None
    for candidate in sorted(inbox.glob(f"*.{kind}")):
        if not candidate.is_file():
            continue
        stat = candidate.stat()
        identity = (candidate, stat.st_size, stat.st_mtime_ns)
        if identity not in checked:
            checked[identity] = digest(candidate)
        if checked[identity] == expected:
            return candidate
    return None


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def apk_info(path):
    from pyaxmlparser import APK

    apk = APK(str(path))
    if not apk.package or not apk.version_code:
        raise ValueError(f"{path.name}: Android manifest lacks a package ID or build code")
    return {"package": apk.package, "version": apk.version_name, "versionCode": int(apk.version_code)}


def verify_publisher(path, entry):
    pins = entry["signerSha256"]
    if not isinstance(pins, list) or not pins:
        raise ValueError("signerSha256 must contain the publisher certificate SHA-256 fingerprints")
    expected = {sha256(pin) for pin in pins}
    verify = subprocess.run(["apksigner", "verify", "--print-certs", str(path)],
                            capture_output=True, text=True)
    if verify.returncode:
        raise ValueError(f"{path.name}: Android signature verification failed")
    actual = set(re.findall(
        r"^(?:V[0-9.]+ )?Signer:?(?: [^\n]+)? certificate SHA-256 digest: ([a-f0-9]{64})$",
        verify.stdout, re.MULTILINE))
    if actual != expected:
        raise ValueError(f"{path.name}: publisher certificates differ from the configured fingerprints")

    apk = apk_info(path)
    if (apk["package"], apk["version"]) != (entry["package"], entry["version"]):
        raise ValueError(f"{path.name}: package ID or version differs from the configured input")
    if "versionCode" in entry and apk["versionCode"] != int(entry["versionCode"]):
        raise ValueError(f"{path.name}: build code differs from the configured input")


def verify_file(path, expected, kind, entry):
    actual = digest(path)
    if expected is not None and actual != expected:
        raise ValueError(f"{path.name}: SHA-256 mismatch (expected {expected}, got {actual})")
    with zipfile.ZipFile(path) as archive:
        if kind == "apk" and "AndroidManifest.xml" not in archive.namelist():
            raise ValueError(f"{path.name}: expected a standalone Android APK")
        if kind == "mpp" and not any(name.endswith(".class") for name in archive.namelist()):
            raise ValueError(f"{path.name}: expected a Morphe patch bundle containing JVM classes")
    if kind == "apk" and "signerSha256" in entry:
        verify_publisher(path, entry)
    return actual


def locked_path(name, expected):
    path = Path(subprocess.check_output(
        ["nix-store", "--print-fixed-path", "sha256", expected, name], text=True).strip())
    if subprocess.run(["nix-store", "--check-validity", str(path)],
                      capture_output=True).returncode == 0:
        return path
    return None


def seed_locked_inputs(lock_path, local_files, args):
    lock = json.loads(lock_path.read_text())
    if lock["schema"] != 1:
        raise ValueError("Unsupported downloader lock schema")
    try:
        urls = json.loads(os.environ.pop("SOLE_MORPHE_INPUT_URLS", "") or "{}")
    except json.JSONDecodeError:
        raise ValueError("SOLE_MORPHE_INPUT_URLS must map IDs to HTTPS URLs") from None
    if not isinstance(urls, dict) or any(not isinstance(url, str) for url in urls.values()):
        raise ValueError("SOLE_MORPHE_INPUT_URLS must map IDs to HTTPS URLs")

    apps = lock.get("apps", {})
    if missing := set(args.app) - apps.keys():
        raise ValueError(f"Unknown app IDs: {', '.join(sorted(missing))}")
    inputs = {}
    for section, kind in (("apps", "apk"), ("patchSources", "mpp")):
        for key, entry in lock.get(section, {}).items():
            if entry["url"] is not None and not (args.fetch_public and kind == "apk"):
                continue
            if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", key) or key in inputs:
                raise ValueError(f"Invalid or duplicate locked input identifier: {key}")
            name = f"{key}.{kind}"
            if entry["name"] != name:
                raise ValueError(f"{key}: expected lock filename {name}")
            inputs[key] = (name, sha256(entry["sha256"]), kind, entry)
    if unknown := (urls.keys() | local_files.keys()) - inputs.keys():
        raise ValueError(f"IDs without local locked inputs: {', '.join(sorted(unknown))}")

    with tempfile.TemporaryDirectory(prefix="sole-locked-inputs-") as directory:
        checked, paths, errors = {}, [], []
        for key, (name, expected, kind, entry) in inputs.items():
            if kind == "apk" and args.app and key not in args.app:
                continue
            try:
                local = local_files.get(key)
                if local is None and (existing := locked_path(name, expected)):
                    print(existing)
                    continue
                if local is None:
                    local = find_inbox(args.inbox, kind, expected, checked)
                path = Path(directory) / name
                if local is not None:
                    shutil.copyfile(local, path)
                    verify_file(path, expected, kind, entry)
                elif kind == "apk":
                    providers = entry.get("providers")
                    if providers is None:
                        page = entry.get("page", "")
                        providers = [{"type": "apkmirror", "page": page}] if (
                            urllib.parse.urlsplit(page).hostname in {"apkmirror.com", "www.apkmirror.com"}
                        ) else []
                    fetch_apk(key, entry, path, providers, args, checked,
                              private_url=urls.get(key, entry["url"]))
                else:
                    try:
                        with fetch(urls[key]) as response, path.open("wb") as output:
                            shutil.copyfileobj(response, output)
                        verify_file(path, expected, kind, entry)
                    except (KeyError, OSError, ValueError, http.client.HTTPException, zipfile.BadZipFile):
                        raise ValueError(f"{key}: supply the locked patch bundle with --file {key}=PATH") from None
            except (OSError, ValueError, zipfile.BadZipFile) as error:
                errors.append(str(error))
            else:
                paths.append(path)
        if errors:
            raise ValueError("\n".join(errors))
        for path in paths:
            subprocess.run(["nix-store", "--add-fixed", "sha256", str(path)], check=True)


def resolve_release(source, expected, local):
    repo = source["repo"]
    if not re.fullmatch(r"[\w.-]+/[\w.-]+", repo, re.ASCII):
        raise ValueError("GitHub repository must have the form owner/repo")
    tag = urllib.parse.quote(source["tag"], safe="")
    if local is not None and expected is not None:
        asset = urllib.parse.quote(source["asset"], safe="")
        return f"https://github.com/{repo}/releases/download/{tag}/{asset}", expected
    with fetch(f"https://api.github.com/repos/{repo}/releases/tags/{tag}") as response:
        release = json.load(response)
    if release["draft"]:
        raise ValueError(f"{repo} has no published release at {source['tag']}")
    asset = next((item for item in release["assets"] if item["name"] == source["asset"]), None)
    if asset is None:
        raise ValueError(f"{repo} release {source['tag']} has no asset named {source['asset']}")
    published = asset.get("digest") or ""
    expected = sha256(published.removeprefix("sha256:")) if published.startswith("sha256:") else None
    return https_url(asset["browser_download_url"]), expected


def lock_entry(key, kind, entry, local, work, args, checked):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", key):
        raise ValueError(f"Invalid input identifier: {key}")
    source = entry["source"]
    source_type = source["type"]
    name = f"{key}.{kind}"
    expected = sha256(source["sha256"]) if "sha256" in source else None
    page = https_url(source["page"]) if "page" in source else None
    url = None

    if source_type in {"manual", "apkmirror", "apkpure"}:
        if expected is None or page is None:
            raise ValueError(f"{key}: {source_type} sources require page and sha256")
    elif source_type == "https":
        url = https_url(source["url"])
    elif source_type == "github-release":
        url, published = resolve_release(source, expected, local)
        if expected is not None and published is not None and expected != published:
            raise ValueError(f"{key}: release digest differs from the configured SHA-256")
        expected = expected or published
    else:
        raise ValueError(f"{key}: unknown source type {source_type!r}")
    providers = source.get("fallbacks", [])
    if source_type in {"apkmirror", "apkpure"}:
        providers = [{"type": source_type, "page": page}, *providers]
    if local is None and expected is not None:
        local = find_inbox(args.inbox, kind, expected, checked)
    verified = False
    if local is None and providers and not args.metadata_only:
        local = work / name
        expected = fetch_apk(key, {**entry, "sha256": expected, "page": page},
                             local, providers, args, checked)
        verified = True
    if local is None and url is not None and (not args.metadata_only or expected is None):
        local = work / name
        with fetch(url) as response, local.open("wb") as output:
            shutil.copyfileobj(response, output)
    staging = None
    if local is not None:
        if args.seed:
            staging = work / name
            if local != staging:
                shutil.copyfile(local, staging)
            local = staging
        if not verified:
            expected = verify_file(local, expected, kind, entry)
    else:
        if "signerSha256" in entry:
            raise ValueError(f"{key}: supply the APK to verify its publisher before writing the lock")
        print(f"{key}: pinned published hash. Use --file {key}=PATH --seed to import the APK.", file=sys.stderr)

    result = {"name": name, "url": url, "sha256": expected}
    if page is not None:
        result["page"] = page
    if providers:
        result["providers"] = providers
    for field in ("package", "version", "versionCode", "abi", "signerSha256"):
        if field in entry:
            result[field] = entry[field]
    return result, staging


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path, nargs="?")
    parser.add_argument("lock", type=Path, nargs="?")
    parser.add_argument("--seed-lock", type=Path, metavar="LOCK",
                        help="Fetch and import exact inputs from the lock without rewriting it")
    parser.add_argument("--apk-info", type=Path, metavar="APK", help="Read package metadata from an APK")
    parser.add_argument("--file", action="append", default=[], metavar="ID=PATH",
                        help="Use a downloaded local file for an input")
    parser.add_argument("--seed", action="store_true", help="Import verified files into the Nix store")
    parser.add_argument("--app", action="append", default=[], metavar="ID",
                        help="Select an app to import with --seed-lock (repeatable)")
    parser.add_argument("--fetch-public", action="store_true",
                        help="Also import APKs with direct public URLs when seeding the lock")
    parser.add_argument("--inbox", type=Path, help="Look for matching files in this download directory")
    parser.add_argument("--browser", action="store_true",
                        help="Open the download page if all automatic sources fail")
    parser.add_argument("--wait", type=int, default=300, metavar="SECONDS",
                        help="Time to wait for each browser download (default: 300)")
    parser.add_argument("--metadata-only", action="store_true",
                        help="Use published digests where available without fetching the files")
    args = parser.parse_args()
    try:
        if args.apk_info is not None:
            print(json.dumps(apk_info(args.apk_info)))
            return
        if args.browser and args.inbox is None:
            args.inbox = Path.home() / "Downloads"
        if args.wait <= 0:
            parser.error("--wait must be positive")
        local = {}
        for override in args.file:
            key, sep, path = override.partition("=")
            if not sep or not key or not path or key in local:
                raise ValueError(f"Expected one --file ID=PATH per input, got {override!r}")
            local[key] = Path(path).resolve()
        if args.seed_lock is not None:
            if args.config or args.lock or args.seed or args.metadata_only:
                parser.error("--seed-lock cannot be combined with lock generation")
            seed_locked_inputs(args.seed_lock, local, args)
            return
        if args.app or args.fetch_public:
            parser.error("--app and --fetch-public require --seed-lock")
        if args.config is None or args.lock is None:
            parser.error("provide CONFIG LOCK or --seed-lock LOCK")
        if args.seed and args.metadata_only:
            parser.error("--metadata-only cannot import inputs")
        if args.config.resolve() == args.lock.resolve():
            raise ValueError("Config and lock must be different files")
        config = json.loads(args.config.read_text())
        if config["schema"] != 1:
            raise ValueError("Unsupported downloader config schema")
        checked = {}
        apps = config.get("apps", {})
        sources = config.get("patchSources", {})
        if set(apps) & set(sources):
            raise ValueError("App and patch source IDs must be distinct")
        if unknown := set(local) - (set(apps) | set(sources)):
            raise ValueError(f"Unknown --file IDs: {', '.join(sorted(unknown))}")
        with tempfile.TemporaryDirectory(prefix="sole-downloader-") as directory:
            work = Path(directory)
            lock = {"schema": 1}
            staged = []
            for section, kind, entries in (("apps", "apk", apps), ("patchSources", "mpp", sources)):
                lock[section] = {}
                for key, entry in sorted(entries.items()):
                    locked, path = lock_entry(key, kind, entry, local.get(key), work, args, checked)
                    lock[section][key] = locked
                    if path is not None:
                        staged.append(path)

            for path in staged:
                subprocess.run(["nix-store", "--add-fixed", "sha256", str(path)], check=True)

        with tempfile.NamedTemporaryFile(mode="w", dir=args.lock.parent, delete=False) as stream:
            temp = Path(stream.name)
        try:
            temp.write_text(json.dumps(lock, indent=2, sort_keys=True) + "\n")
            temp.replace(args.lock)
        finally:
            temp.unlink(missing_ok=True)
    except (KeyError, TypeError, ValueError, OSError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"downloader: {error}\n")


if __name__ == "__main__":
    main()
