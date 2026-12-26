#!/bin/bash
# One-time setup for the local e2e harness: a stable code signing identity.
#
# macOS ties the Screen Recording grant to the app's code signature. Ad-hoc signatures
# (the default for local builds) change on every build, so the grant is lost each time.
# With a fixed certificate the designated requirement stays the same
# (identifier "com.shotshot.app.debug" and the certificate's hash), so the grant survives
# rebuilds. scripts/e2e/run.sh signs its build with this identity when it exists.
#
# What it does (no sudo):
#   1. Creates a self-signed certificate "ShotShot Local Dev" (RSA 2048, 10 years) whose only
#      purpose is code signing (extendedKeyUsage = codeSigning, not a CA).
#   2. Imports it with its private key into the login keychain, letting codesign use the key.
#   3. Trusts it for code signing only, in your user trust settings. macOS asks for your login
#      password in a dialog here. Without this trust the certificate is not a "valid" signing
#      identity, and xcodebuild refuses to use it.
#
# Usage: scripts/e2e/setup-signing.sh            create (does nothing if it already exists)
#        scripts/e2e/setup-signing.sh --remove   delete the identity and its trust setting
#
# If codesign asks to access the key during a build, choose "Always Allow".

set -euo pipefail

NAME="ShotShot Local Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl  # LibreSSL: its PKCS#12 files import into the keychain as is

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if [ "${1:-}" = "--remove" ]; then
    if ! security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; then
        echo "No \"$NAME\" certificate in the login keychain."
        exit 0
    fi
    security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/cert.pem"
    security remove-trusted-cert "$TMP/cert.pem" 2>/dev/null || true
    security delete-identity -c "$NAME" "$KEYCHAIN"
    echo "Removed \"$NAME\". The e2e build falls back to ad-hoc signing."
    exit 0
fi

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" is already a valid code signing identity. Nothing to do."
    exit 0
fi

if security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; then
    # A previous run imported it but the trust step did not finish.
    echo "Found \"$NAME\" but it is not trusted for code signing yet."
    security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/cert.pem"
else
    echo "Creating the self-signed certificate \"$NAME\"..."
    cat > "$TMP/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no

[dn]
CN = $NAME

[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF
    "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -config "$TMP/openssl.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2> /dev/null

    # The PKCS#12 password only protects the file in transit to `security import`.
    # (Not `tr < /dev/urandom | head`: tr dies of SIGPIPE, which pipefail turns into an exit.)
    P12_PASSWORD=$("$OPENSSL" rand -hex 16)
    "$OPENSSL" pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
        -out "$TMP/identity.p12" -passout "pass:$P12_PASSWORD"

    echo "Importing it into the login keychain..."
    # -T: apps allowed to use the private key without asking.
    security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$P12_PASSWORD" \
        -T /usr/bin/codesign -T /usr/bin/security
fi

echo "Trusting it for code signing (macOS asks for your password)..."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep "\"$NAME\""; then
    echo
    echo "Done. Next:"
    echo "  scripts/e2e/run.sh"
    echo "then grant Screen Recording to the e2e build when macOS asks (System Settings >"
    echo "Privacy & Security > Screen & System Audio Recording), and run it again."
else
    echo "\"$NAME\" is still not listed as a valid code signing identity:"
    security find-identity -p codesigning
    exit 1
fi
