#!/usr/bin/env bash
# Repozytorium pakietów PapierOS: zwykły katalog z plikami, który można wystawić na dowolnym serwerze WWW.
#   ./repozytorium.sh klucz              tworzy klucz podpisujący (raz)
#   ./repozytorium.sh dodaj plik.deb...  dodaje nowe wersje, przelicza spis i podpisuje
#   ./repozytorium.sh wloz plik.deb...   tylko dodaje pliki, bez klucza; podpisze je GitHub po zgodzie właściciela
#   ./repozytorium.sh podpisz            przelicza spis i podpisuje to, co leży w repo/pool
#   ./repozytorium.sh usun nazwa wersja  wycofuje jedną wersję
#   ./repozytorium.sh lista              pokazuje zawartość
#   ./repozytorium.sh sprawdz            sprawdza podpis i sumy
#   ./repozytorium.sh pakiet             buduje papieros-repozytorium.deb (wymaga ADRES)
set -euo pipefail
KATALOG=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=ustawienia.env
. "$KATALOG/ustawienia.env"
export GNUPGHOME=$KLUCZE
umask 022

blad() { echo "Błąd: $*" >&2; exit 1; }

# Do wkładania plików i pakietu z adresem wystarczy dpkg
programy=(dpkg-deb)
case ${1:-} in wloz | lista | pakiet) ;; *) programy+=(gpg gpgv apt-ftparchive) ;; esac
for p in "${programy[@]}"; do
  command -v "$p" >/dev/null || blad "brakuje programu $p. Zainstaluj: sudo apt install gnupg gpgv apt-utils dpkg"
done

odcisk() { gpg --batch --with-colons --list-secret-keys papieros-repozytorium 2>/dev/null | awk -F: '/^fpr/{print $10; exit}'; }

# Klucz publiczny leży obok skryptu i jest jawny. Pilnuje też, żeby nie podpisać niczego innym kluczem.
PUBLICZNY=$KATALOG/papieros.gpg

wymagaj_klucza() {
  KLUCZ=$(odcisk)
  [[ -n $KLUCZ ]] || blad "nie ma klucza w $KLUCZE. Utwórz go: ./repozytorium.sh klucz"
  if [[ -e $PUBLICZNY ]] && ! gpg --batch --with-colons --show-keys "$PUBLICZNY" | grep -q "^fpr:.*:$KLUCZ:"; then
    blad 'to inny klucz niż w papieros.gpg. Zainstalowane systemy odrzuciłyby taki podpis.'
  fi
}

# Hasło klucza może przyjść w zmiennej HASLO_KLUCZA (GitHub). Bez niej zapyta o nie gpg.
podpis() {
  if [[ -n ${HASLO_KLUCZA:-} ]]; then
    gpg --quiet --batch --yes -u "$KLUCZ" --pinentry-mode loopback --passphrase-fd 3 "$@" 3<<<"$HASLO_KLUCZA"
  else gpg --quiet --batch --yes -u "$KLUCZ" "$@"; fi
}

klucz() {
  [[ -z $(odcisk) ]] || blad "klucz już istnieje: $(odcisk). Nowy odciąłby zainstalowane systemy od aktualizacji."
  [[ $(realpath -m "$KLUCZE")/ != "$KATALOG"/* ]] || blad 'katalog kluczy nie może leżeć w katalogu repozytorium.'
  install -d -m 700 "$KLUCZE"
  local haslo=()
  # Bez terminala (testy) klucz powstaje bez hasła
  [[ -t 0 ]] || haslo=(--pinentry-mode loopback --passphrase '')
  gpg --quiet --batch "${haslo[@]}" --quick-generate-key 'papieros-repozytorium' ed25519 sign never
  gpg --batch --yes --export -o "$PUBLICZNY" "$(odcisk)"
  cat <<INFO
Klucz utworzony: $(odcisk)
Zrób kopię katalogu $KLUCZE w bezpiecznym miejscu, na przykład na pendrivie.
Kto go zdobędzie, może podpisać dowolny pakiet jako PapierOS. Bez niego nie wydasz aktualizacji.
INFO
}

przelicz() {
  local dists=dists/$GALAZ arch kat nowe
  cd "$REPO"
  # Spis powstaje obok i zastępuje stary dopiero gotowy, więc błąd w połowie niczego nie psuje
  nowe=$(mktemp -d "$REPO/.nowe.XXXXXX")
  # shellcheck disable=SC2064
  trap "rm -rf '$nowe'" EXIT
  chmod 755 "$nowe"
  arch=amd64
  kat=$nowe/main/binary-$arch
  mkdir -p "$kat"
  apt-ftparchive --arch "$arch" packages pool > "$kat/Packages"
  gzip -9nk "$kat/Packages"
  # Kopie pod nazwą sumy: apt dostaje spójny spis także w trakcie wysyłania nowego
  mkdir -p "$kat/by-hash/SHA256"
  for f in "$kat"/Packages*; do cp "$f" "$kat/by-hash/SHA256/$(sha256sum < "$f" | cut -d' ' -f1)"; done
  # Na GitHubie poprzedniego spisu nie ma na dysku. Kto pobrał go przed chwilą, jeszcze o niego zapyta.
  if [[ ! -d $dists && $ADRES == https://* ]]; then
    for f in Packages Packages.gz; do
      if curl -fsS -m 30 -o "$nowe/stary" "$ADRES/$dists/main/binary-$arch/$f" 2>/dev/null; then
        cp -n "$nowe/stary" "$kat/by-hash/SHA256/$(sha256sum < "$nowe/stary" | cut -d' ' -f1)"
      fi
      rm -f "$nowe/stary"
    done
  fi
  if [[ -d $dists/main/binary-$arch/by-hash/SHA256 ]]; then
    cp -n "$dists/main/binary-$arch/by-hash/SHA256/"* "$kat/by-hash/SHA256/" 2>/dev/null || true
  fi
  # Najpierw poza katalogiem, żeby Release nie policzył samego siebie
  apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=PapierOS -o APT::FTPArchive::Release::Label=PapierOS \
    -o APT::FTPArchive::Release::Suite="$GALAZ" -o APT::FTPArchive::Release::Codename="$GALAZ" \
    -o APT::FTPArchive::Release::Components=main -o APT::FTPArchive::Release::Architectures=amd64 \
    -o APT::FTPArchive::Release::Acquire-By-Hash=yes \
    -o APT::FTPArchive::DoByHash=false \
    release "$nowe" > "$nowe.Release"
  mv "$nowe.Release" "$nowe/Release"
  podpis --clearsign -o "$nowe/InRelease" "$nowe/Release"
  podpis --armor --detach-sign -o "$nowe/Release.gpg" "$nowe/Release"
  mkdir -p dists
  if [[ -d $dists ]]; then mv "$dists" "$nowe.stare"; fi
  mv "$nowe" "$dists"
  rm -rf "$nowe.stare"
  trap - EXIT
  gpg --batch --yes --export -o papieros.gpg "$KLUCZ"
}

podpisz() {
  wymagaj_klucza
  przelicz
  sprawdz
}

dodaj() {
  wymagaj_klucza
  wloz "$@"
  ((dodane)) || return 0
  podpisz
}

wloz() {
  local plik nazwa wersja arch cel najnowsza
  dodane=0
  (($#)) || blad 'podaj pliki .deb.'
  # Najpierw sprawdzamy wszystkie, dopiero potem kopiujemy: albo wchodzą wszystkie, albo żaden
  for plik in "$@"; do
    dpkg-deb --info "$plik" >/dev/null 2>&1 || blad "$plik nie jest poprawnym pakietem."
    nazwa=$(dpkg-deb -f "$plik" Package) wersja=$(dpkg-deb -f "$plik" Version) arch=$(dpkg-deb -f "$plik" Architecture)
    [[ $arch == all || $arch == amd64 ]] || blad "$nazwa: architektura $arch nie jest obsługiwana."
    cel=$REPO/pool/$nazwa/${nazwa}_${wersja//:/%3a}_$arch.deb
    if [[ -e $cel ]] && ! cmp -s "$plik" "$cel"; then
      blad "$nazwa $wersja już jest, ale z inną zawartością. Podnieś numer wersji, bo systemy nie zauważą zmiany."
    fi
    najnowsza=$(wersje "$nazwa" | tail -n 1)
    if [[ -n $najnowsza ]] && dpkg --compare-versions "$wersja" lt "$najnowsza"; then
      blad "$nazwa: jest już nowsza wersja ($najnowsza), a dodajesz $wersja."
    fi
  done
  for plik in "$@"; do
    nazwa=$(dpkg-deb -f "$plik" Package) wersja=$(dpkg-deb -f "$plik" Version) arch=$(dpkg-deb -f "$plik" Architecture)
    cel=$REPO/pool/$nazwa/${nazwa}_${wersja//:/%3a}_$arch.deb
    [[ -e $cel ]] && { echo "Bez zmian: $nazwa $wersja"; continue; }
    install -D -m 644 "$plik" "$cel"
    echo "Dodano: $nazwa $wersja"
    dodane=1
  done
}

wersje() { # od najstarszej do najnowszej, według reguł Debiana
  local f v lista=() i j t
  for f in "$REPO/pool/$1"/*.deb; do [[ -e $f ]] && lista+=("$(dpkg-deb -f "$f" Version)"); done
  for ((i = 0; i < ${#lista[@]}; i++)); do
    for ((j = i + 1; j < ${#lista[@]}; j++)); do
      if dpkg --compare-versions "${lista[i]}" gt "${lista[j]}"; then t=${lista[i]} lista[i]=${lista[j]} lista[j]=$t; fi
    done
  done
  for v in "${lista[@]}"; do echo "$v"; done
}

usun() {
  (($# == 2)) || blad 'podaj nazwę i wersję.'
  [[ $1 =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || blad 'nieprawidłowa nazwa.'
  wymagaj_klucza
  local f znalezione=''
  for f in "$REPO/pool/$1"/*.deb; do
    if [[ -e $f && $(dpkg-deb -f "$f" Version) == "$2" ]]; then rm -- "$f"; znalezione=1; fi
  done
  [[ -n $znalezione ]] || blad "nie ma $1 $2."
  przelicz
  echo "Wycofano: $1 $2. Zainstalowane systemy zostaną przy tej wersji, dopóki nie pojawi się nowsza."
}

lista() {
  local k
  for k in "$REPO"/pool/*/; do [[ -d $k ]] && echo "$(basename "$k"): $(wersje "$(basename "$k")" | paste -sd' ')"; done
}

sprawdz() {
  local suma rozmiar plik
  gpgv --quiet --keyring "$REPO/papieros.gpg" "$REPO/dists/$GALAZ/InRelease" 2>/dev/null >/dev/null || blad 'podpis jest nieprawidłowy.'
  while read -r suma rozmiar plik; do
    [[ $(stat -c %s "$REPO/dists/$GALAZ/$plik") == "$rozmiar" ]] || blad "zły rozmiar: $plik"
    [[ $(sha256sum < "$REPO/dists/$GALAZ/$plik") == "$suma  -" ]] || blad "zła suma: $plik"
  done < <(awk '/^[A-Z]/{s=0} s{print $1, $2, $3} /^SHA256:/{s=1}' "$REPO/dists/$GALAZ/Release")
  while read -r plik suma; do
    [[ $(sha256sum < "$REPO/$plik") == "$suma  -" ]] || blad "zła suma: $plik"
  done < <(awk '/^Filename:/{f=$2} /^SHA256:/{print f, $2}' "$REPO/dists/$GALAZ/main/binary-amd64/Packages")
  if grep -rlq 'PRIVATE KEY' "$REPO"; then blad 'w repozytorium leży klucz prywatny!'; fi
  echo 'Podpis i sumy się zgadzają.'
}

pakiet() {
  [[ -e $PUBLICZNY ]] || blad 'nie ma klucza publicznego papieros.gpg. Utwórz klucz: ./repozytorium.sh klucz'
  [[ $ADRES =~ ^(https?|file):/ ]] || blad 'ustaw ADRES w ustawienia.env.'
  local tmp wersja=${WERSJA:-1.0.0}
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  chmod 755 "$tmp"
  mkdir -p "$tmp/DEBIAN" "$tmp/usr/share/keyrings" "$tmp/etc/apt/sources.list.d" "$tmp/etc/apt/preferences.d" "$KATALOG/wynik"
  cp "$PUBLICZNY" "$tmp/usr/share/keyrings/papieros.gpg"
  sed "s|@ADRES@|$ADRES|; s|@GALAZ@|$GALAZ|" "$KATALOG/pakiet/papieros.sources" > "$tmp/etc/apt/sources.list.d/papieros.sources"
  cp "$KATALOG/pakiet/papieros.pref" "$tmp/etc/apt/preferences.d/papieros.pref"
  chmod -R u=rwX,go=rX "$tmp"
  printf '%s\n' /etc/apt/sources.list.d/papieros.sources /etc/apt/preferences.d/papieros.pref > "$tmp/DEBIAN/conffiles"
  cat > "$tmp/DEBIAN/control" <<DANE
Package: papieros-repozytorium
Version: $wersja
Architecture: all
Maintainer: Projekt PapierOS <root@localhost>
Depends: ca-certificates
Section: admin
Priority: optional
Description: Adres i klucz repozytorium pakietow PapierOS
 Dzieki niemu nowe wersje PapierOS przychodza zwyklym apt upgrade.
DANE
  dpkg-deb --root-owner-group -Zxz --build "$tmp" "$KATALOG/wynik/papieros-repozytorium_${wersja}_all.deb"
}

komenda=${1:-}
(($#)) && shift
case $komenda in
  klucz | dodaj | wloz | podpisz | usun | lista | sprawdz | pakiet) "$komenda" "$@" ;;
  *) sed -n '2,10s/^# \{0,1\}//p' "$0" ;;
esac
