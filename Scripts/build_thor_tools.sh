#!/bin/bash
# Compila gli strumenti che girano SUL THOR (Linux ARM64, binari statici musl):
#   nszrs (nsz-rs 0.3.0, MIT, https://github.com/alucryd/oxyromon) → Resources/thor/nszrs
# Requisiti: brew install rustup zig && rustup default stable && rustup target add aarch64-unknown-linux-musl
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
TARGET=aarch64-unknown-linux-musl
WRAP="$(mktemp -d)"
trap 'rm -rf "$WRAP"' EXIT
# zig come compilatore C (serve a zstd-sys) e come linker
# cc-rs passa "--target=<triple Rust>", che zig non capisce: lo scartiamo (il target lo dà -target).
cat > "$WRAP/cc" <<'SH'
#!/bin/sh
# Scarta anche -Wl,--fix-cortex-a53-843419 (opzione del linker che zig non supporta; riguarda solo i Cortex-A53).
for a in "$@"; do shift; case "$a" in --target=*|-Wl,--fix-cortex-a53-843419) ;; *) set -- "$@" "$a";; esac; done
exec zig cc -target aarch64-linux-musl "$@"
SH
printf '#!/bin/sh\nexec zig ar "$@"\n' > "$WRAP/ar"
chmod +x "$WRAP/cc" "$WRAP/ar"
export CC_aarch64_unknown_linux_musl="$WRAP/cc"
export AR_aarch64_unknown_linux_musl="$WRAP/ar"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER="$WRAP/cc"
# crt statico; i file di avvio (crt1.o…) li fornisce zig, non quelli "self-contained" di Rust (eviterebbe _start doppio)
# --remap-path-prefix: nel binario niente percorsi con il nome utente di chi compila (~/.cargo/registry…)
export RUSTFLAGS="-C target-feature=+crt-static -C link-self-contained=no --remap-path-prefix=$HOME=~ -C strip=symbols"
cargo install nsz-rs --version 0.3.0 --locked --target "$TARGET" --root "$WRAP/out" --bin nszrs
mkdir -p Resources/thor
cp "$WRAP/out/bin/nszrs" Resources/thor/nszrs
file Resources/thor/nszrs
echo "OK: Resources/thor/nszrs"
