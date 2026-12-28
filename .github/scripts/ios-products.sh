#!/usr/bin/env bash
# Pass only this workflow run's Build/Products between matching simulator jobs.
set -euo pipefail
products="$RUNNER_TEMP/DerivedData/Build/Products"
transfer="$RUNNER_TEMP/TestProducts"
evidence="$RUNNER_TEMP/CIArtifacts"
{
  cat "$evidence/revision.txt"
  echo "$SIMULATOR_CLASS"
  uname -m
  cat "$evidence/toolchain.log"
} > "$evidence/products.txt"

check_plan() {
  plans=("$products"/*.xctestrun)
  if [[ ${#plans[@]} != 1 || ! -s "${plans[0]}" ]]; then
    echo "Expected exactly one nonempty .xctestrun in $products" >&2
    exit 1
  fi
}

case "$1" in
  pack)
    check_plan
    mkdir -p "$transfer"
    cp "$evidence/products.txt" "$transfer/"
    # Artifact ZIPs alone lose executable permissions and framework symlinks.
    tar -cf "$transfer/products.tar" -C "$products" .
    ;;
  restore)
    cmp "$evidence/products.txt" "$transfer/products.txt"
    mkdir -p "$products"
    tar -xf "$transfer/products.tar" -C "$products"
    check_plan
    echo "XCTESTRUN=${plans[0]}" >> "$GITHUB_ENV"
    ;;
  *) echo "Expected pack or restore" >&2; exit 1 ;;
esac
