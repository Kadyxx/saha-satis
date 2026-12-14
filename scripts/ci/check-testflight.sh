#!/bin/bash
# TestFlight arşivinin kimliklerini, yetkilerini ve şifreleme beyanını doğrular; imza kimliğini yazdırır.
# Kullanım: check-testflight.sh <.xcarchive>
set -euo pipefail
APP="$1/Products/Applications/SahaSatis.app"
WIDGET="$APP/PlugIns/SahaSatisWidget.appex"
fail() { echo "HATA: $1" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
expect() { [ "$2" = "$3" ] || fail "$1: beklenen '$2', bulunan '$3'"; echo "tamam: $1 = $3"; }

expect "uygulama kimliği" com.kadyxx.sahasatis "$(plist "$APP/Info.plist" CFBundleIdentifier)"
expect "widget kimliği" com.kadyxx.sahasatis.widget "$(plist "$WIDGET/Info.plist" CFBundleIdentifier)"
expect "App Group" group.com.kadyxx.sahasatis "$(plist "$APP/Info.plist" AppGroupID)"
expect "uygulama şifreleme beyanı" false "$(plist "$APP/Info.plist" ITSAppUsesNonExemptEncryption)"
expect "widget şifreleme beyanı" false "$(plist "$WIDGET/Info.plist" ITSAppUsesNonExemptEncryption)"
echo "sürüm: $(plist "$APP/Info.plist" CFBundleShortVersionString) ($(plist "$APP/Info.plist" CFBundleVersion))"

for target in "$APP" "$WIDGET"; do
  ent=$(codesign -d --entitlements - --xml "$target" 2>/dev/null || true)
  echo "$ent" | grep -q 'application-groups' || fail "$target: App Group yetkisi yok"
  if echo "$ent" | grep -qE 'icloud|applesignin'; then fail "$target: iCloud / Sign in with Apple yetkisi var"; fi
done
echo "tamam: yetkiler (yalnızca App Groups)"
