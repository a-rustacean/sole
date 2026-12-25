{ runCommand, jdk_headless, morphe }:

runCommand "sole-clone.mpp" { nativeBuildInputs = [ jdk_headless ]; } ''
  mkdir -p classes/META-INF/morphe
  cp ${../scripts/SoleClone.java} SoleClone.java
  javac --release 17 -cp ${morphe}/share/morphe/morphe.jar \
    -d classes SoleClone.java
  cat > manifest <<'EOF'
  Manifest-Version: 1.0
  Name: Sole clone
  Version: 1.0.0
  Description: Give a cloned APK its own Android namespace.
  EOF
  cat > classes/META-INF/morphe/patch-classes <<'EOF'
  version=1
  max-class-file-version=61
  sole.morphe.SoleClone
  EOF
  jar --create --file "$out" --manifest manifest --date=2000-01-01T00:00:00Z -C classes .
''
