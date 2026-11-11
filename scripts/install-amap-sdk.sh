#!/bin/bash
set -euo pipefail

# Download the pinned SDK archives through the Codex in-app browser first.
downloads="${1:?Usage: bash scripts/install-amap-sdk.sh /path/to/downloads}"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$project_root/Vendor/AMap"

verify_archive() {
    local filename="$1" expected="$2" actual
    actual="$(shasum -a 256 "$downloads/$filename")"
    if [[ "${actual%% *}" != "$expected" ]]; then
        echo "SDK checksum mismatch: $filename" >&2
        exit 1
    fi
}

verify_archive AMap_iOS_Foundation_NO_IDFA_Lib_V1.9.4.zip e812db2c83e2542e8bcd1d6904e03d49fa1a2e20b33772e1c3f1ede14d5dd552
verify_archive AMap_iOS_3DMap_Lib_V11.3.100.zip 231fedcd79532932864a9b39717164cb6a3267bf53dc5d755bf9894ebba04af7
verify_archive AMap_iOS_Search_Lib_V9.8.1.zip d11e0b418319c74abf5228611f678b58130eac791e267d6d6e3e7ec9f41b2007

mkdir -p "$vendor"
unzip -qo "$downloads/AMap_iOS_Foundation_NO_IDFA_Lib_V1.9.4.zip" -d "$vendor"
unzip -qo "$downloads/AMap_iOS_3DMap_Lib_V11.3.100.zip" -d "$vendor"
unzip -qo "$downloads/AMap_iOS_Search_Lib_V9.8.1.zip" -d "$vendor"
cp "$project_root/Config/AMapPrivacy/AMapFoundationKit-NO-IDFA.xcprivacy" "$vendor/AMapFoundationKit.framework/PrivacyInfo.xcprivacy"
cp "$project_root/Config/AMapPrivacy/MAMapKit.xcprivacy" "$vendor/MAMapKit.framework/PrivacyInfo.xcprivacy"
cp "$project_root/Config/AMapPrivacy/AMapSearchKit.xcprivacy" "$vendor/AMapSearchKit.framework/PrivacyInfo.xcprivacy"
echo "Installed pinned AMap SDKs and official privacy manifests in Vendor/AMap."
