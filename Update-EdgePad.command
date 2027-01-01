#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "Для сборки EdgePad нужна macOS." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1 || ! xcrun --sdk macosx --show-sdk-version >/dev/null 2>&1; then
    echo "Для сборки установи Xcode или Command Line Tools с macOS SDK 26 или новее." >&2
    exit 1
fi
identity="${EDGEPAD_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f .signing-identity ]]; then
    identity="$(tr -d '[:space:]' < .signing-identity)"
fi
available="$(/usr/bin/security find-identity -v -p codesigning)"
if [[ -z "$identity" ]]; then
    candidates="$(awk '/"Apple Development: / && length($2)==40 {print $2}' <<< "$available" | sort -u)"
    if [[ -z "$candidates" ]]; then
        echo "Нет доступных сертификатов Apple Development. Проверь «Мои сертификаты» в связке login." >&2
        exit 1
    elif [[ "$candidates" == *$'\n'* ]]; then
        echo "Доступно несколько сертификатов. Запиши выбранный отпечаток в .signing-identity." >&2
        echo "$candidates" >&2
        exit 1
    fi
    identity="$candidates"
fi
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "Неверный отпечаток сертификата."; exit 1; }
if ! grep -Fiq "$identity" <<< "$available"; then
    echo "Выбранный сертификат недоступен. Проверь доверие к издателю и закрытый ключ в связке login." >&2
    /usr/bin/security find-identity -p codesigning | grep -Fi "$identity" || true
    exit 1
fi
export EDGEPAD_SIGN_IDENTITY="$identity"
if [[ ! -e .signing-identity ]]; then printf '%s\n' "$identity" > .signing-identity; fi
echo "При первом переходе на сертификат macOS может повторно запросить разрешения и доступ к ранее созданным элементам Связки ключей."
new_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
echo "Проверяю проект и собираю EdgePad ${new_version}…"
bash test.sh
out="$(mktemp -d /tmp/EdgePad-update.XXXXXXXX)"
bash build.sh "$out"
app="$out/EdgePad.app"
dest="/Applications/EdgePad.app"
codesign --verify --strict "$app"
manual() {
    echo "Выйди из EdgePad и перенеси выделенную сборку в «Программы» через Finder."
    open -R "$app"
    exit 0
}
[[ -d "$dest" && ! -L "$dest" && -w /Applications ]] || manual
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$dest/Contents/Info.plist")"
if [[ "$bundle" != ru.justsurp.EdgePad || ( "$version" != 1.12.8 && "$version" != 1.12.9 && "$version" != 1.12.10 && "$version" != 1.12.11 && "$version" != 1.12.12 && "$version" != 1.12.13 && "$version" != 1.13.0 && "$version" != 1.13.1 && "$version" != 1.14.0 && "$version" != "$new_version" ) ]]; then
    echo "В «Программах» другая версия. Автоматическая замена пропущена."
    open -R "$app"
    exit 0
fi
echo "Готово. Выйди из EdgePad кнопкой «Выйти». Старую версию сохраню в архиве в папке build."
read -r -p "Заменить EdgePad $version в «Программах» и открыть новую версию? [y/N] " choice
case "$choice" in y|Y|да|Да) ;; *) echo "Приложение не изменено. Новая сборка в $out"; exit 0;; esac
if pgrep -x EdgePad >/dev/null; then
    echo "EdgePad ещё работает."
    manual
fi
# Stage on the destination volume. Keep the existing app in place until the
# staged signature and backup have both been verified. No sudo or TCC edits.
stage="$(mktemp -d "/Applications/.EdgePad-update.XXXXXXXX")" || manual
backup="$(mktemp -d "$PWD/build/backup.XXXXXXXX")/EdgePad-$version-backup.zip"
ditto -c -k --sequesterRsrc --keepParent "$dest" "$backup"
unzip -tq "$backup" >/dev/null
echo "Резервная копия — $backup"
ditto "$app" "$stage/new.app"
codesign --verify --strict "$stage/new.app"
rollback() {
    if [[ -d "$stage/old.app" && ! -e "$dest" ]]; then
        mv "$stage/old.app" "$dest"
    fi
}
trap rollback EXIT
mv "$dest" "$stage/old.app"
mv "$stage/new.app" "$dest"
if ! codesign --verify --strict "$dest"; then
    mv "$dest" "$stage/failed.app"
    exit 1
fi
trap - EXIT
rm -rf "$stage/old.app"
rmdir "$stage"
open "$dest"
