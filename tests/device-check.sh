set -eu
probe=$(mktemp -d)
trap 'rm -rf "$probe"' EXIT
cat > "$probe/flake.nix" <<'FLAKE'
{
  outputs = { self }: {
    value = "sole";
    packages.x86_64-linux.default = derivation {
      name = "sole-offline-probe";
      system = "x86_64-linux";
      builder = "/bin/sh";
      args = [ "-c" "printf sole > \"$out\"" ];
    };
  };
}
FLAKE
nix --version
test "$(nix --offline eval --raw "path:$probe#value")" = sole
output=$(nix --offline build --no-link --print-out-paths "path:$probe")
test "$(cat "$output")" = sole
touch "$HOME/.sole-offline-ok"
