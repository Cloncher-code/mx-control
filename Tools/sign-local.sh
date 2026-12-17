#!/bin/zsh
set -euo pipefail
umask 077
app="${1:?app path required}"
vault="$HOME/Library/Application Support/MX Control/Signing"
mkdir -p "$vault"
p12="$vault/MXControl.p12"
# Keep the persistent signing key outside the sources and the app. No trust
# settings or login keychain entries are needed for a local code identity.
temp=$(mktemp -d)
kc="$temp/build.keychain-db"
function finish_mx_signing {
    if [[ -e "$kc" ]]; then /usr/bin/security delete-keychain "$kc"; fi
    for f in "$temp"/{cert.pem,key.pem,config,pass,local.p12}; do
        if [[ -f "$f" ]]; then unlink "$f"; fi
    done
    rmdir "$temp" 2>/dev/null || true
}
trap finish_mx_signing EXIT
if [[ ! -e "$p12" && ! -e "$vault/pass" ]]; then
    cat > "$temp/config" <<'CONFIG'
[req]
prompt = no
distinguished_name = local
x509_extensions = sign
[local]
CN = MX Control Local Build
[sign]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CONFIG
    /usr/bin/openssl rand -hex 32 > "$temp/pass"
    /usr/bin/openssl req -new -x509 -sha256 -newkey rsa:3072 -nodes -days 3650 -config "$temp/config" -out "$temp/cert.pem" -keyout "$temp/key.pem" 2>"$temp/key-generation.log" || { cat "$temp/key-generation.log"; exit 1; }
    unlink "$temp/key-generation.log"
    /usr/bin/openssl pkcs12 -export -in "$temp/cert.pem" -inkey "$temp/key.pem" -passout "file:$temp/pass" -out "$temp/local.p12"
    mv "$temp/pass" "$vault/pass"
    mv "$temp/local.p12" "$p12"
fi
/usr/bin/openssl pkcs12 -in "$p12" -passin "file:$vault/pass" -nokeys -out "$temp/cert.pem"
hash=$(/usr/bin/openssl x509 -in "$temp/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)
[[ ${#hash} == 40 ]]
secret=$(/usr/bin/openssl rand -hex 32)
/usr/bin/security create-keychain -p "$secret" "$kc"
/usr/bin/security unlock-keychain -p "$secret" "$kc"
/usr/bin/security import "$p12" -k "$kc" -P "$(<"$vault/pass")" -T /usr/bin/codesign
/usr/bin/codesign --force --keychain "$kc" --sign "$hash" --timestamp=none --requirements "=designated => identifier \"app.mxcontrol.personal\" and certificate leaf = H\"$hash\"" "$app"
/usr/bin/codesign --verify --strict --verbose "$app"
