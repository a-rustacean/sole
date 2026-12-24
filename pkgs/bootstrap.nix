{ lib, runCommand, closureInfo, zip, runtimePkgs, config, evaluated, proot, targetSystem }:

let
  inherit (runtimePkgs) bash coreutils util-linuxMinimal;
  inherit (config.environment.files) login loginInner;
  inherit (config.nix) package;
  generation = evaluated.activationPackage;
  initialize = runtimePkgs.writeScript "sole-initialize" ''
    #!${bash}/bin/bash
    set -euo pipefail
    export PATH=${lib.makeBinPath [ coreutils package ]}
    export NIX_REMOTE=local
    export NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

    exec 9>/usr/lib/sole/initialize.lock
    ${util-linuxMinimal}/bin/flock 9
    if [[ ! -f /usr/lib/sole/registration ]]; then
      exit 0
    fi

    account=${lib.escapeShellArg config.user.userName}
    group=${lib.escapeShellArg config.user.group}
    printf '%s:x:%s:%s::%s:%s\n' "$account" "$(id -u)" "$(id -g)" "$HOME" ${lib.escapeShellArg config.user.shell} > /usr/lib/sole/passwd
    printf '%s:x:%s:%s\n' "$group" "$(id -g)" "$account" > /usr/lib/sole/group

    nix-store --init
    nix-store --load-db < /usr/lib/sole/registration
    ln -sfn ${generation} /nix/var/nix/gcroots/sole-initial
    SOLE_INITIAL_ACTIVATION=1 ${generation}/activate
    rm -f /nix/var/nix/gcroots/sole-initial /usr/lib/sole/registration
  '';
  closure = closureInfo { rootPaths = [ generation initialize ]; };
in
runCommand "sole-bootstrap-${targetSystem}" {
  nativeBuildInputs = [ zip ];
} ''
  mkdir -p "$out" root/{.l2s,bin,dev/shm,etc,root,tmp,usr/bin,usr/lib/sole,nix/store}
  mkdir -p root/nix/var/nix/{db,gcroots,profiles/per-user/${lib.escapeShellArg config.user.userName}}

  while IFS= read -r path; do
    cp -a "$path" "root/nix/store/"
  done < ${closure}/store-paths
  chmod -R u+rwX root/nix/store

  install -m 0755 ${login} root/bin/login
  install -m 0755 ${proot}/bin/proot-static root/bin/proot-static
  ln -s ${config.environment.binSh} root/bin/sh
  ln -s ${config.environment.usrBinEnv} root/usr/bin/env
  install -m 0644 ${loginInner} root/usr/lib/login-inner
  install -m 0755 ${initialize} root/usr/lib/sole/initialize
  install -m 0644 ${closure}/registration root/usr/lib/sole/registration

  ln -s ${config.build.etc}/etc root/etc/static
  while IFS= read -r -d "" path; do
    relative="''${path#${config.build.etc}/etc/}"
    mkdir -p "root/etc/$(dirname "$relative")"
    ln -s "/etc/static/$relative" "root/etc/$relative"
  done < <(find ${config.build.etc}/etc -type l -print0)

  cd root
  find . -type f -perm /111 -printf '%P\n' | LC_ALL=C sort > EXECUTABLES.txt
  while IFS= read -r -d "" link; do
    printf '%s←%s\n' "$(readlink "$link")" "''${link#./}"
    rm "$link"
  done < <(find . -type l -print0 | LC_ALL=C sort -z) > SYMLINKS.txt
  TZ=UTC find . -exec touch --no-dereference -t 198001010000 {} +
  find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | TZ=UTC zip -q -6 -X "$out/environment.zip" -@
''
