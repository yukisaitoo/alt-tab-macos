#!/usr/bin/env bash

set -eu
# the helper paths below, and the temporary key files, are relative to the repo root
cd "$(dirname "$0")/../.."

certificateFile="codesign"
certificatePassword=$(openssl rand -base64 12)
certificateName="Local Self-Signed"

# a second certificate with the same name makes the identity ambiguous for codesign. `-c` matches any name
# that CONTAINS the string, so the exact label is checked.
if security find-certificate -a -c "$certificateName" 2>/dev/null | grep -Fq "\"labl\"<blob>=\"$certificateName\""; then
  if security find-identity -v -p codesigning | grep -Fq "\"$certificateName\""; then
    echo "A \"$certificateName\" certificate is already set up; nothing to do."
    exit 0
  fi
  echo "A \"$certificateName\" certificate exists but is not a valid code-signing identity."
  echo "Delete it in Keychain Access (login > Certificates), then run this script again."
  exit 1
fi

# don't leave the unencrypted private key in the repo folder, whether the steps below succeed or fail
trap 'rm -f $certificateFile.conf $certificateFile.crt $certificateFile.key $certificateFile.p12' EXIT

scripts/codesign/generate_selfsigned_certificate.sh "$certificateFile" "$certificatePassword"
scripts/codesign/import_certificate_into_main_keychain.sh "$certificateFile" "$certificatePassword"
