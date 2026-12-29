# Aktualizacje PapierOS

Stąd PapierOS pobiera nowe wersje swoich części. To repozytorium pakietów apt, a nie kod źródłowy.
Od Palarni 0.21 instalują się same nad ranem. Można je też zainstalować w panelu Palarnia (Ustawienia, Serwer, „Zainstaluj poprawki”) albo poleceniem `papieros dymek`.

Nie usuwaj z `repo/pool` poprzednich wersji. Serwery pobierają je przed zmianą, żeby móc się cofnąć, a bez nich samoczynna aktualizacja nie ruszy.

## Nowe wydanie

1. `./repozytorium.sh wloz nowy-pakiet.deb` sprawdza pakiet i kopiuje go do `repo/pool`. Klucz nie jest potrzebny.
2. Commit i push do `main`.
3. W zakładce Actions właściciel zatwierdza wydanie. Dopiero wtedy GitHub dostaje klucz, podpisuje spis i publikuje go.

Przed zatwierdzeniem sprawdź, czy zmieniło się tylko `repo/pool`. Kto zmieni skrypt albo `.github` i dostanie zgodę, może odczytać klucz.

`papieros.gpg` to jawny klucz publiczny. Klucz prywatny jest tylko w sekretach środowiska `wydanie` i w kopii właściciela.
