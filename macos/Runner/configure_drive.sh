#!/bin/sh
# Register the callback scheme for the same client configured in Dart.
set -eu
for encoded in $(echo "${DART_DEFINES:-}" | tr ',' ' '); do
  define=$(echo "$encoded" | base64 -D)
  case "$define" in
    GOOGLE_DRIVE_CLIENT_ID=*.apps.googleusercontent.com)
      client=${define#*=}
      scheme="com.googleusercontent.apps.${client%.apps.googleusercontent.com}"
      plist="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
      /usr/libexec/PlistBuddy -c "Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 $scheme" "$plist"
      ;;
  esac
done
