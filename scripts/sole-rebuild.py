"""Build and activate a Sole flake, then install its signed Morphe APKs."""

import argparse
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def run(*command):
    subprocess.run(command, check=True)


def output(*command):
    return subprocess.check_output(command, text=True).strip()


def snapshot(reference):
    flake, _, configuration = reference.partition("#")
    configuration = configuration or "default"
    if not flake or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", configuration):
        raise ValueError("Use --flake PATH or --flake PATH#CONFIGURATION")
    metadata = json.loads(output("nix", "flake", "metadata", "--json", "--no-update-lock-file", flake))
    return f"path:{metadata['path']}#nixOnDroidConfigurations.{configuration}"


def build(link, *installable):
    run("nix", "build", "--no-update-lock-file", "--print-build-logs", "--out-link", link, *installable)
    return link.resolve(strict=True)


def activation(reference, link):
    proot = Path("/nix/var/nix/profiles/nix-on-droid/filesystem/bin/proot-static").resolve()
    if proot.is_file() and proot.parent.parent.parent == Path("/nix/store"):
        flake, configuration = reference.split("#", 1)
        selector = configuration.split(".")[1]
        expression = (
            f"let config = (builtins.getFlake {json.dumps(flake)}).nixOnDroidConfigurations.{selector}; "
            f"in config.soleRuntimeActivation (builtins.storePath {json.dumps(str(proot.parent.parent))})"
        )
        return build(link, "--impure", "--expr", expression)
    return build(link, f"{reference}.activationPackage")


@contextmanager
def switch_lock(state):
    state.mkdir(parents=True, exist_ok=True, mode=0o700)
    if state.stat().st_mode & 0o077:
        raise ValueError(f"Restrict {state} to your account with chmod 700")
    with (state / "switch.lock").open("a") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("Another sole-rebuild is running") from None
        yield


def signing_key(state, tools):
    signer = state / "signing"
    if not signer.exists():
        with tempfile.TemporaryDirectory(prefix="new-key-", dir=state) as directory:
            staging = Path(directory) / "signing"
            staging.mkdir(mode=0o700)
            openssl = tools / "openssl"
            pem = staging / "key.pem"
            generate = subprocess.run(
                [openssl, "req", "-x509", "-newkey", "rsa:3072", "-nodes", "-days", "10000",
                 "-subj", "/CN=Sole APK signing", "-keyout", pem, "-out", staging / "certificate.pem"],
                capture_output=True, text=True)
            if generate.returncode:
                raise ValueError(f"Could not generate the APK signing key: {generate.stderr.strip()}")
            run(openssl, "pkcs8", "-topk8", "-nocrypt", "-in", pem, "-outform", "DER",
                "-out", staging / "key.pk8")
            pem.unlink()
            staging.rename(signer)
    key, certificate = signer / "key.pk8", signer / "certificate.pem"
    if not key.is_file() or not certificate.is_file():
        raise ValueError(f"The existing signing identity is incomplete at {signer}")
    return key, certificate


def seed_inputs(args, inputs, work, tools):
    lock = work / "inputs.json"
    lock.write_text(json.dumps(inputs))
    arguments = [tools / "downloader", "--seed-lock", lock, "--fetch-public"]
    if args.inbox:
        arguments += ["--inbox", args.inbox]
    if args.browser:
        arguments += ["--browser"]
    for file in args.file:
        arguments += ["--file", file]
    run(*arguments)


def sign_apks(reference, jobs, work, state, tools):
    key, certificate = signing_key(state, tools)
    signer = tools / "apksigner"
    # The Android SDK launcher runs sed and xargs from PATH.
    os.environ["PATH"] = f"{tools}{os.pathsep}{os.environ['PATH']}"
    signed = {}
    for job in jobs:
        apk = build(work / f"build-{job}", f"{reference}.morpheApks.{job}") / "patched.apk"
        staged = work / f"{job}.apk"
        run(signer, "sign", "--key", key, "--cert", certificate,
            "--v4-signing-enabled", "false", "--out", staged, apk)
        run(signer, "verify", staged)
        info = json.loads(output(tools / "downloader", "--apk-info", staged))
        package = info["package"]
        if not re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_]*(?:\.[a-zA-Z][a-zA-Z0-9_]*)+", package):
            raise ValueError(f"{job}: invalid Android package ID {package!r}")
        if package in signed:
            raise ValueError(f"Multiple jobs produced Android package {package}")
        signed[package] = staged
        print(f"Signed {job} ({package}, build {info['versionCode']})", flush=True)
    return signed


def save_apks(signed, destination):
    # Android reads the APKs asynchronously through content URIs.
    destination.mkdir(mode=0o700, exist_ok=True)
    saved = {}
    for package, staged in signed.items():
        saved[package] = staged.replace(destination / f"{package}.apk")
    return saved


def install_apks(installer, signed):
    pending = []
    for package, apk in signed.items():
        print(f"Opening Android installer for {package}", flush=True)
        try:
            run(installer, "--content-type", "application/vnd.android.package-archive", apk)
        except (OSError, subprocess.CalledProcessError) as error:
            print(f"Could not open the installer for {package}: {error}", file=sys.stderr)
            pending.append(package)
            continue
        try:
            answer = input(f"Return to Sole after Android finishes. Did {package} install? [y/N] ")
        except EOFError:
            answer = ""
        if answer.strip().lower() != "y":
            pending.append(package)
    if pending:
        raise ValueError(f"Generation switched. Installation pending for {', '.join(pending)}")


def switch(args):
    reference = snapshot(args.flake)
    plan = json.loads(output("nix", "eval", "--json", "--no-update-lock-file", f"{reference}.soleRebuild"))
    current_app = os.environ.get("TERMUX_APP__PACKAGE_NAME")
    if current_app != plan["applicationId"]:
        raise ValueError(f"Run this switch inside Sole with app ID {plan['applicationId']}")
    jobs = plan["jobs"]
    if jobs and not args.no_install and (not plan["installerEnabled"] or not sys.stdin.isatty()):
        raise ValueError("Open a Sole terminal with termux-open enabled, or pass --no-install")
    if any(not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", job) for job in jobs):
        raise ValueError("APK job IDs must contain only ASCII letters, digits, hyphens and underscores")

    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "sole"
    os.umask(0o077)
    with switch_lock(state), tempfile.TemporaryDirectory(prefix="switch-", dir=state) as directory:
        work = Path(directory)
        signed = {}
        if jobs:
            print("Fetching locked APK inputs", flush=True)
            tools = build(work / "tools", f"{reference}.soleRebuildTools") / "bin"
            seed_inputs(args, plan["inputs"], work, tools)
            print("Building and signing patched APKs", flush=True)
            signed = sign_apks(reference, jobs, work, state, tools)
        print("Building Sole activation package", flush=True)
        generation = activation(reference, work / "generation")
        installer = generation / "nix-on-droid-path/bin/termux-open"
        if signed and not args.no_install and not installer.is_file():
            raise ValueError("The selected generation does not provide termux-open")
        run(generation / "activate")
        print("Sole generation switched", flush=True)
        if signed:
            destination = state / "apks"
            saved = save_apks(signed, destination)
            if args.no_install:
                print(f"Signed APKs ready in {destination}", flush=True)
            else:
                install_apks(installer, saved)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["switch"])
    parser.add_argument("--flake", required=True, help="Sole flake path with optional #configuration")
    parser.add_argument("--inbox", type=Path, help="Directory containing original APKs")
    parser.add_argument("--browser", action="store_true", help="Allow browser fallback for APK downloads")
    parser.add_argument("--file", action="append", default=[], metavar="ID=PATH",
                        help="Use a local file for a locked input")
    parser.add_argument("--no-install", action="store_true", help="Save signed APKs and skip Android installation")
    args = parser.parse_args()
    try:
        switch(args)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"sole-rebuild: {error}\n")
    except KeyboardInterrupt:
        parser.exit(130, "sole-rebuild: interrupted\n")


if __name__ == "__main__":
    main()
