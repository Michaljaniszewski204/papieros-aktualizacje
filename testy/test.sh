#!/bin/bash
# Pełny test w jednorazowym kontenerze Debiana 13: stary system -> repozytorium -> aktualizacja -> próby oszustwa.
# Katalogi: /repo-src (ten katalog), /v01 /v02 /v03 (pakiety kolejnych wersji)
umask 022
set -u # bez pipefail: grep -q zamyka potok wcześniej, co wyglądałoby jak błąd
wynik=0
ok() { if eval "$2" >/tmp/o 2>&1; then echo "OK   $1"; else echo "ZLE  $1"; sed 's/^/     /' /tmp/o | tail -8; wynik=1; fi; }
cp -r /repo-src /r; cd /r; rm -rf repo wynik
export KLUCZE=/root/klucze ADRES=http://127.0.0.1:8099 DEBIAN_FRONTEND=noninteractive
R=./repozytorium.sh
ok 'dodawanie bez klucza jest odrzucane' '! $R dodaj /v01/*.deb'
ok 'klucz powstaje' '$R klucz </dev/null'
ok 'drugi klucz jest odrzucany' '! $R klucz </dev/null'
ok 'pierwsze wersje dodane' '$R dodaj /v01/*.deb'
ok 'pakiet z adresem powstaje' '$R pakiet'
(cd repo && exec python3 -m http.server 8099 >/dev/null 2>&1) & sleep 1
ok 'pakiet repozytorium instaluje się' 'apt-get install -y --no-install-recommends ./wynik/papieros-repozytorium_1.0.0_all.deb'
ok 'apt update przyjmuje podpis' 'apt-get update -o APT::Update::Error-Mode=any'
ok 'instalacja starych wersji z repozytorium' 'apt-get install -y --no-install-recommends papieros-polecenie=0.1.0 papieros-start=0.1.0 palarnia=0.6.1'
ok 'nowe wersje dodane' '$R dodaj /v02/*.deb'
apt-get update -qq
ok 'papieros dymek aktualizuje' 'papieros dymek -t && dpkg -s papieros-polecenie | grep -q "Version: 0.2.0" && dpkg -s palarnia | grep -q "Version: 0.7.0"'
ok 'instalacja pakietu systemowego' 'apt-get install -y --no-install-recommends papieros-system'
ok 'nazwa wydania 0.2' 'papieros wersja; papieros wersja | grep -q "PapierOS 0.2 Virginia (Debian 13)" && papieros stan | grep -q Virginia'
ok 'reinstalacja base-files zachowuje nazwę' 'apt-get install -y --reinstall base-files && grep Virginia /etc/os-release'
ok 'podmiana pliku Debiana odświeża resztę' 'grep -q "^ID=debian" /etc/os-release && dpkg -V papieros-system'
ok 'wersja 0.3 dodana' '$R dodaj /v03/*.deb'
ok 'aktualizacja zmienia nazwę na Burley' 'papieros dymek -t && papieros wersja | grep -q "0.3 Burley"'
ok 'ponowne dodanie tego samego nic nie zmienia' '$R dodaj /v03/*.deb | grep -q "Bez zmian"'
ok 'starsza wersja jest odrzucana' '! $R dodaj /tmp/stara.deb'
mkdir -p /tmp/f/DEBIAN; printf 'Package: papieros-polecenie\nVersion: 0.3.0\nArchitecture: all\nMaintainer: x <x@localhost>\nDescription: x\n' > /tmp/f/DEBIAN/control; dpkg-deb --root-owner-group -b /tmp/f /tmp/inna.deb >/dev/null
ok 'ta sama wersja z inną treścią jest odrzucana' '! $R dodaj /tmp/inna.deb'
printf 'Package: openssh-server\nVersion: 99:1\nArchitecture: all\nMaintainer: x <x@localhost>\nDescription: x\n' > /tmp/f/DEBIAN/control; dpkg-deb --root-owner-group -b /tmp/f /tmp/ssh.deb >/dev/null
$R dodaj /tmp/ssh.deb >/dev/null; apt-get update -qq
ok 'obcy pakiet z repozytorium nie zastąpi pakietu Debiana' '! apt-get -s upgrade | grep -q "openssh-server.*99" && apt-cache policy openssh-server | grep "Candidate: 1:"'
ok 'wycofanie wersji' '$R usun openssh-server 99:1 && ! grep -q openssh repo/dists/stabilne/main/binary-amd64/Packages'
cp -r repo /tmp/kopia
sed -i 's/^Description: Polecenie/Description: Podmiana/' repo/dists/stabilne/main/binary-amd64/Packages; gzip -9nkf repo/dists/stabilne/main/binary-amd64/Packages; rm -rf repo/dists/stabilne/main/binary-amd64/by-hash
ok 'skrypt wykrywa podmieniony spis' '! $R sprawdz'
rm -rf /var/lib/apt/lists/127*
ok 'apt odrzuca podmieniony spis' '! apt-get update -o APT::Update::Error-Mode=any'
cp /tmp/kopia/dists/stabilne/main/binary-amd64/Packages* repo/dists/stabilne/main/binary-amd64/
sed -i 's/^Origin: PapierOS/Origin: Oszust/' repo/dists/stabilne/InRelease; rm repo/dists/stabilne/Release.gpg; rm -rf /var/lib/apt/lists/127*
ok 'apt odrzuca zmieniony podpisany plik' '! apt-get update -o APT::Update::Error-Mode=any'
ok 'w repozytorium i pakietach nie ma klucza prywatnego' '! grep -rl "PRIVATE KEY" repo wynik && ! gpg --batch --show-keys --with-colons repo/papieros.gpg | grep -q ^sec'
ok 'usunięcie papieros-system przywraca Debiana' 'apt-get remove -y papieros-system && grep "PRETTY_NAME=\"Debian" /etc/os-release && ! dpkg-divert --list | grep os-release'
# Droga przez GitHub: osoba bez klucza wkłada pliki, a podpisuje osobny komputer z kluczem chronionym hasłem
rm -rf /g; cp -r /repo-src /g; cd /g; rm -rf repo
export GNUPGHOME=/root/g1; install -d -m 700 $GNUPGHOME; gpg --batch --quiet --pinentry-mode loopback --passphrase 'próbne hasło' --quick-generate-key papieros-repozytorium ed25519 sign never
gpg --batch --export -o papieros.gpg papieros-repozytorium
gpg --batch --pinentry-mode loopback --passphrase 'próbne hasło' --armor --export-secret-keys papieros-repozytorium >/root/tajny.asc; unset GNUPGHOME
export KLUCZE=/root/brak ADRES=
ok 'wkładanie nie wymaga klucza' '$R wloz /v02/*.deb && [[ ! -e repo/dists ]]'
ok 'bez klucza nie da się podpisać' '! $R podpisz'
install -d -m 700 /root/g2; GNUPGHOME=/root/g2 gpg --batch --quiet --import /root/tajny.asc; export KLUCZE=/root/g2
ok 'złe hasło klucza jest odrzucane' '! HASLO_KLUCZA=zle $R podpisz && [[ ! -e repo/dists ]]'
gpgconf --homedir /root/g2 --kill gpg-agent
ok 'podpis z hasłem ze zmiennej' 'HASLO_KLUCZA="próbne hasło" $R podpisz'
ok 'klucz publiczny jest ten sam co w pakiecie' 'cmp papieros.gpg repo/papieros.gpg'
ok 'obcy klucz jest odrzucany' 'cp /r/papieros.gpg papieros.gpg; ! HASLO_KLUCZA="próbne hasło" $R podpisz'
exit $wynik
