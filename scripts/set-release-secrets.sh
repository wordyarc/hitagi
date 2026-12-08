#!/usr/bin/env bash
set -euo pipefail

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

(($# == 0)) || { echo "usage: scripts/set-release-secrets.sh" >&2; exit 2; }

cd "$(dirname "$0")/.."

environment='repos/{owner}/{repo}/environments/release'
gh api --method PUT "$environment" --input - >/dev/null <<'JSON'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
[[ -n $(gh api "$environment/deployment-branch-policies" --jq '.branch_policies[] | select(.type == "tag" and .name == "v*")') ]] ||
  gh api --method POST "$environment/deployment-branch-policies" -f name='v*' -f type=tag >/dev/null

identity=ashenarx-development
password=$(uuidgen)
certificate=$(PASSWORD=$password swift - "$identity" <<'SWIFT'
import Foundation
import Security

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

let name = CommandLine.arguments[1]
let password = ProcessInfo.processInfo.environment["PASSWORD"]!
let query: [CFString: Any] = [
  kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true,
]
var items: CFTypeRef?
guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess else {
  fail("no identities in the keychain")
}
let matches = (items as! [SecIdentity]).filter { identity in
  var certificate: SecCertificate?
  SecIdentityCopyCertificate(identity, &certificate)
  return certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? } == name
}
guard matches.count == 1 else { fail("\(matches.count) identities named \(name) in the keychain") }

var parameters = SecItemImportExportKeyParameters()
parameters.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
parameters.passphrase = Unmanaged.passRetained(password as AnyObject)
var data: CFData?
let status = SecItemExport(matches[0], .formatPKCS12, [], &parameters, &data)
guard status == errSecSuccess, let data else {
  fail("cannot export \(name): \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")")
}
print((data as Data).base64EncodedString())
SWIFT
) || die "cannot export the signing identity $identity"

secret() {
  printf '%s' "$2" | gh secret set "$1" --env release
}

secret CODESIGN_CERTIFICATE "$certificate"
secret CODESIGN_CERTIFICATE_PASSWORD "$password"
