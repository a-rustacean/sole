{
  pkgs,
  morphe ? pkgs.callPackage ../pkgs/morphe.nix { },
  name ? "patched-app",
  apk,
  bundles,
  optionsFile ? null,
  clonePackageId ? null,
  gmsCoreSupport ? true,
}:

let
  inherit (pkgs) lib;
  clonePatch = pkgs.callPackage ../pkgs/sole-clone-patch.nix { inherit morphe; };

  prepareSelection =
    { file, enable ? [ ], disable ? [ ] }:
    let
      gmsCoreDisabled = builtins.elem "GmsCore support" disable;
      cloneDisabled = builtins.elem "Clone app" disable;
      # GmsCore support requires Clone app, so do not auto-enable it when the
      # selection excludes either patch.
      autoGmsCore = gmsCoreSupport && !gmsCoreDisabled && !cloneDisabled;
      morpheCloneSelected =
        !cloneDisabled && (
          autoGmsCore
          || builtins.elem "GmsCore support" enable
          || builtins.elem "Clone app" enable
        );
      requestedEnable =
        lib.optional (morpheCloneSelected && clonePackageId != null) "Clone app"
        ++ lib.optional autoGmsCore "GmsCore support";
    in {
      inherit file disable;
      enable = lib.unique (requestedEnable ++ enable);
    };

  selections = map prepareSelection bundles;
  usesMorpheClone = clonePackageId != null && lib.any
    (selection:
      builtins.elem "Clone app" selection.enable
      && !(builtins.elem "Clone app" selection.disable))
    selections;
  usesSoleClone = clonePackageId != null && !usesMorpheClone;
  patchBundles =
    selections
    ++ lib.optional usesSoleClone {
      file = clonePatch;
      enable = [ "Sole clone" ];
    };

  bundleArgs = lib.concatMap (
    { file, enable ? [ ], disable ? [ ] }:
    [ "--patches" "${file}" ]
    ++ lib.concatMap (
      patch:
      [ "--enable" patch ]
      ++ lib.optionals (patch == "Clone app" && clonePackageId != null) [
        "--options"
        "packageName=${clonePackageId}"
      ]
    ) enable
    ++ lib.concatMap (patch: [ "--disable" patch ]) disable
  ) patchBundles;

  optionsArgs = lib.optionals (optionsFile != null) [
    "--options-file" "${optionsFile}"
  ];

  requested = builtins.toJSON (lib.unique (
    lib.concatMap (bundle: bundle.enable or [ ]) bundles
    ++ lib.optional usesMorpheClone "Clone app"
    ++ lib.optional usesSoleClone "Sole clone"
  ));
in
assert lib.assertMsg (bundles != [ ]) "mkPatchedApk requires at least one Morphe patch bundle";
pkgs.runCommand name ({
  nativeBuildInputs = [ morphe ];
} // lib.optionalAttrs usesSoleClone {
  SOLE_CLONE_PACKAGE_ID = clonePackageId;
}) ''
  export HOME="$TMPDIR/home"
  export MORPHE_DATA_DIR="$TMPDIR/morphe"
  mkdir -p "$HOME" "$out"

  # Give Morphe a writable input with the APK extension it expects.
  cp ${lib.escapeShellArg "${apk}"} input.apk
  morphe patch ${lib.escapeShellArgs (bundleArgs ++ optionsArgs)} \
    --exclusive --unsigned --save-original=OFF \
    --temporary-files-path "$TMPDIR/patch-work" --result-file "$TMPDIR/report.json" \
    --out "$out/patched.apk" input.apk
  test -s "$out/patched.apk"
  ${lib.getExe pkgs.jq} -e --argjson requested ${lib.escapeShellArg requested} '
    .success and (.failedPatches | length == 0) and
    (.appliedPatches as $applied | ($requested - $applied | length == 0))
  ' "$TMPDIR/report.json" > /dev/null
  ${lib.optionalString (clonePackageId != null) ''
    printf '%s\n' ${lib.escapeShellArg clonePackageId} > "$out/clone-package-id"
  ''}
''
