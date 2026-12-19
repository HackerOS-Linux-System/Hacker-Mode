class Sys {
  // Zmienne środowiskowe.
  foreign static getenv(name)          // String albo null
  foreign static setenv(name, value)
  foreign static unsetenv(name)

  // System plików.
  foreign static mkdtemp(template)     // np. "/tmp/hm.XXXXXX" -> ścieżka
  foreign static chmod(path, mode)     // np. 0o700 podane jako liczba (448)
  foreign static fileMode(path)        // uprawnienia (st_mode & 07777) albo -1
  foreign static isExecutable(path)    // Bool

  // Uruchamia program [argv] (lista; bez powłoki). [timeout] w sekundach
  // (0 = bez limitu; po przekroczeniu zabijana jest cała grupa procesów,
  // a kod wyjścia to 124 - jak w `timeout`). [capture] = przechwyć stdout,
  // [quietErr] = stderr do /dev/null. Zwraca [kodWyjścia, stdout].
  foreign static run(argv, timeout, capture, quietErr)

  foreign static isSocket(path)        // Bool (jak `[ -S ścieżka ]`)
  foreign static uid()                 // efektywny identyfikator użytkownika
  foreign static selfExe()             // ścieżka do działającego runnera

  // Zastępuje bieżący proces programem [argv] (jak `exec`). Gdy [logPath]
  // nie jest null, stdout i stderr trafiają do tego pliku (`> plik 2>&1`).
  // Nie wraca, chyba że exec się nie uda (wtedy przerywa fiber z błędem).
  foreign static exec(argv, logPath)

  // Uruchamia program w tle (jak `cmd > plik 2>&1 &`), zwraca pid.
  foreign static spawn(argv, logPath)
  // Sprawdza proces potomny bez czekania: -1 = nadal działa, inaczej kod
  // wyjścia (proces zostaje wtedy zebrany).
  foreign static poll(pid)
  // Czeka na zakończenie procesu potomnego i zwraca jego kod wyjścia.
  foreign static wait(pid)
  foreign static kill(pid, signal)
  // Po `watch(pid)` SIGINT/SIGTERM dla runnera zabija też ten proces
  // (odpowiednik `trap 'kill $pid' INT TERM`).
  foreign static watch(pid)
  foreign static unwatch()
  foreign static sleep(seconds)

  foreign static time()                // czas uniksowy w sekundach
  foreign static out(text)             // synchroniczny zapis na stdout
  foreign static err(text)             // synchroniczny zapis na stderr
  foreign static exit(code)            // natychmiastowe zakończenie procesu

  // Szuka programu w PATH (jak `command -v`).
  static which(name) {
    if (name.contains("/")) return isExecutable(name) ? name : null
    var path = getenv("PATH")
    if (path == null) return null
    for (dir in path.split(":")) {
      if (dir == "") continue
      var candidate = dir + "/" + name
      if (isExecutable(candidate)) return candidate
    }
    return null
  }
}
