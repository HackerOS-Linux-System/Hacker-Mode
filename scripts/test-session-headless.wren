#!/usr/bin/env wren
// Test sesji bez GPU i bez monitora. Sprawdza REALNY cykl życia skryptu sesji:
// wybór kompozytora z config.json, kopiowanie rc.xml, start kompozytora, start
// powłoki z WAYLAND_DISPLAY i zakończenie kompozytora po wyjściu powłoki.
//
//   1. rozstrzyganie kompozytora (env > config.json > stary config > labwc)
//   2. ścieżka labwc z ATRAPĄ labwc (zawsze; sprawdza generowanego klienta)
//   3. ścieżka comphwde z atrapami comphwde/hacker-mode-ipcctl (wymaga python3)
//   4. prawdziwy labwc w trybie headless (tylko gdy `labwc` jest zainstalowany)
//
// Wymaga: `wren`, `std` (dirt install), coreutils. Użycie:
//   wren scripts/test-session-headless.wren
import "io" for File
import "os" for Process
import "std/sys" for Sys
import "std/fs" for Fs
import "std/path" for Path

class Test {
  static tmp { __tmp }
  static tmp=(value) { __tmp = value }

  // Odpowiednik `trap 'rm -rf "$TMP"' EXIT` + `exit`.
  static finish(code) {
    if (__tmp != null && __tmp != "" && __tmp != "/") Fs.removeAll(__tmp)
    Sys.exit(code)
  }

  static fail(message) {
    Sys.err("FAIL: %(message)\n")
    finish(1)
  }

  static pass(message) { Sys.out("ok:   %(message)\n") }

  static check(condition, okMessage, failMessage) {
    if (condition) pass(okMessage) else fail(failMessage)
  }

  static write(path, text) {
    if (!Fs.write(path, text)) fail("nie można zapisać %(path)")
  }

  static lines(path) { File.read(path).split("\n") }

  // Izolowane HOME/XDG.
  static newEnv() {
    Sys.run(["rm", "-rf", tmp + "/home"], 0, false, false)   // (Fs.removeAll odmawia usuwania $HOME)
    Fs.mkdirp(tmp + "/home")
    Fs.mkdirp(tmp + "/run")
    Sys.chmod(tmp + "/run", 448)  // 0700
    Sys.setenv("HOME", tmp + "/home")
    Sys.setenv("XDG_RUNTIME_DIR", tmp + "/run")
    for (name in ["XDG_CONFIG_HOME", "XDG_STATE_HOME", "HACKER_MODE_COMPOSITOR",
                  "DBUS_SESSION_BUS_ADDRESS", "HACKER_MODE_IPC_SOCKET"]) {
      Sys.unsetenv(name)
    }
  }

  // Polecenie uruchamiające launcher sesji. Gdy plik nie ma bitu wykonywalności
  // (np. po rozpakowaniu archiwum, które gubi uprawnienia), idzie przez `sh`.
  static command(session, args) {
    var argv = Sys.isExecutable(session) ? [session] : ["sh", session]
    return argv + args
  }

  // `$("$SESSION" --print-compositor)` — stdout bez końcowych newline'ów.
  static compositor(session, quietErr) {
    var result = Sys.run(command(session, ["--print-compositor"]), 0, true, quietErr)
    return result[1].trimEnd("\n")
  }

  static fakeBin(name, body) {
    var path = tmp + "/fakebin/" + name
    write(path, body)
    Sys.chmod(path, 493)  // 0755
    return path
  }

  static run() {
    var scriptPath = File.realPath(Process.allArguments[1])
    var here = Path.dirname(scriptPath)
    var session = here + "/hacker-mode-session"
    var baseTmp = Sys.getenv("TMPDIR", "/tmp")
    tmp = Sys.mkdtemp(baseTmp + "/hm-session-test.XXXXXX")
    Fs.mkdirp(tmp + "/fakebin")
    // launcher ma użyć TEGO SAMEGO interpretera, który uruchomił test
    Sys.setenv("HACKER_MODE_WREN", Sys.selfExe())
    var realPath = Sys.getenv("PATH", "/usr/bin:/bin")

    // --- 1. rozstrzyganie kompozytora ---------------------------------------
    newEnv()
    check(compositor(session, false) == "labwc", "domyślnie labwc", "domyślny kompozytor")

    var home = Sys.getenv("HOME")
    var config = home + "/.config/Hacker-Mode/config.json"
    Fs.mkdirp(home + "/.config/Hacker-Mode")

    write(config, "{\"compositor\": \"comphwde\"}\n")
    check(compositor(session, false) == "comphwde", "config.json -> comphwde", "config.json")

    write(config, "{\"compositor\": \"COMPHWDE\", \"theme\":\"dark\"}\n")
    check(compositor(session, false) == "comphwde", "wielkość liter ignorowana", "case")

    Sys.setenv("HACKER_MODE_COMPOSITOR", "labwc")
    var fromEnv = compositor(session, false)
    Sys.unsetenv("HACKER_MODE_COMPOSITOR")
    check(fromEnv == "labwc", "zmienna środowiskowa ma pierwszeństwo", "env")

    write(config, "{\"compositor\": \"sway\"}\n")
    check(compositor(session, true) == "labwc", "nieznana wartość -> labwc", "nieznana wartość")

    newEnv()
    home = Sys.getenv("HOME")
    Fs.mkdirp(home + "/.config/hacker-mode")
    write(home + "/.config/hacker-mode/config.json", "{\"compositor\": \"comphwde\"}\n")
    check(compositor(session, false) == "comphwde", "stary config.json (migracja)", "legacy")

    // --- 2. labwc z atrapą ---------------------------------------------------
    newEnv()
    home = Sys.getenv("HOME")
    config = home + "/.config/Hacker-Mode/config.json"
    var fakeLog = tmp + "/fake.log"
    var shellEnv = tmp + "/shell-env.txt"
    var fakeShell = fakeBin("fake-shell", [
      "#!/bin/sh",
      "{",
      "  echo \"compositor=$HACKER_MODE_COMPOSITOR\"",
      "  echo \"wayland=$WAYLAND_DISPLAY\"",
      "  echo \"session_type=$XDG_SESSION_TYPE\"",
      "  echo \"desktop=$XDG_CURRENT_DESKTOP\"",
      "} > \"%(shellEnv)\"",
      "exit 0",
      ""
    ].join("\n"))
    // atrapa labwc: `labwc -C dir -s klient` odpala klienta; `labwc --exit` tylko loguje
    fakeBin("labwc", [
      "#!/bin/sh",
      "if [ \"$1\" = \"--exit\" ]; then echo exit >> \"%(fakeLog)\"; exit 0; fi",
      "while [ $# -gt 0 ]; do",
      "  case \"$1\" in -C) cdir=$2; shift 2;; -s) client=$2; shift 2;; *) shift;; esac",
      "done",
      "echo \"cdir=$cdir\" >> \"%(fakeLog)\"",
      "WAYLAND_DISPLAY=wayland-fake \"$client\"",
      ""
    ].join("\n"))
    Sys.setenv("PATH", tmp + "/fakebin:" + realPath)
    Sys.setenv("HACKER_MODE_SHELL_BIN", fakeShell)
    Sys.setenv("HACKER_MODE_TEMPLATE_DIR", here + "/labwc")
    Sys.setenv("HACKER_MODE_DBUS_WRAPPED", "1")  // bez dbus-run-session w teście

    var rc = Sys.run(command(session, []), 40, false, false)[0]
    check(rc == 0, "sesja (atrapa labwc) zakończyła się kodem 0", "sesja z atrapą labwc: kod %(rc)")
    check(File.exists(shellEnv), "powłoka wystartowała", "powłoka nigdy nie wystartowała")
    var env = lines(shellEnv)
    check(env.contains("compositor=labwc"), "powłoka widzi HACKER_MODE_COMPOSITOR=labwc", "brak HACKER_MODE_COMPOSITOR")
    check(env.contains("wayland=wayland-fake"), "powłoka dostała WAYLAND_DISPLAY od kompozytora", "brak WAYLAND_DISPLAY")
    check(env.contains("session_type=wayland") && env.contains("desktop=HackerMode"),
          "XDG_SESSION_TYPE/XDG_CURRENT_DESKTOP ustawione", "zmienne XDG")
    check(File.exists(fakeLog) && lines(fakeLog).contains("exit"),
          "klient wywołał `labwc --exit` po wyjściu powłoki", "brak `labwc --exit`")
    check(File.exists(config), "utworzono domyślny config.json", "config.json")
    check(Sys.fileMode(config) == 384, "config.json ma uprawnienia 600", "uprawnienia config.json")
    var rcXml = home + "/.config/Hacker-Mode/labwc/rc.xml"
    check(File.exists(rcXml) && File.read(rcXml).contains("hacker-mode:generated"),
          "skopiowano rc.xml", "rc.xml")
    // własny rc.xml (bez znacznika) nie może być nadpisany
    write(rcXml, "<labwc_config/>\n")
    Fs.remove(shellEnv)
    Sys.run(command(session, []), 40, false, true)
    check(lines(rcXml).contains("<labwc_config/>"), "własny rc.xml zachowany", "własny rc.xml został nadpisany")

    // --- 3. comphwde z atrapami (wymaga python3 do gniazda unix) -------------
    if (Sys.which("python3") == null) {
      Sys.out("SKIP: brak python3 - pomijam test ścieżki comphwde\n")
    } else {
      newEnv()
      home = Sys.getenv("HOME")
      Fs.removeAll(fakeLog)
      Sys.setenv("HACKER_MODE_COMPOSITOR", "comphwde")
      Sys.setenv("HACKER_MODE_SHELL_BIN", fakeShell)
      Sys.setenv("HACKER_MODE_IPC_SOCKET", tmp + "/run/sde/comphwde-hacker-mode.sock")
      fakeBin("comphwde", [
        "#!/usr/bin/env python3",
        "import os, socket, sys, time",
        "if os.environ.get('FAKE_COMPHWDE_FAIL'): sys.exit(3)",
        "p = os.environ['HACKER_MODE_IPC_SOCKET']",
        "os.makedirs(os.path.dirname(p), exist_ok=True)",
        "s = socket.socket(socket.AF_UNIX); s.bind(p); s.listen(1)",
        "time.sleep(1.5)",
        "sys.exit(0)",
        ""
      ].join("\n"))
      fakeBin("hacker-mode-ipcctl", "#!/bin/sh\necho \"ipcctl $*\" >> \"%(fakeLog)\"\n")

      rc = Sys.run(command(session, []), 40, false, false)[0]
      check(rc == 0, "sesja comphwde zakończyła się kodem kompozytora (0)", "sesja comphwde: kod %(rc)")
      check(File.exists(fakeLog) && lines(fakeLog).contains("ipcctl launch %(fakeShell)"),
            "powłoka zlecona przez `hacker-mode-ipcctl launch`", "brak wywołania ipcctl launch")

      Fs.removeAll(tmp + "/run/sde")
      Sys.setenv("FAKE_COMPHWDE_FAIL", "1")
      rc = Sys.run(command(session, []), 40, false, true)[0]
      check(rc != 0, "przedwczesny koniec comphwde -> sesja kończy się błędem", "sesja nie zauważyła śmierci comphwde")
      Sys.unsetenv("FAKE_COMPHWDE_FAIL")
    }

    // --- 4. prawdziwy labwc (headless) ---------------------------------------
    Sys.setenv("PATH", realPath)
    Sys.unsetenv("HACKER_MODE_COMPOSITOR")
    Sys.unsetenv("HACKER_MODE_IPC_SOCKET")
    if (Sys.which("labwc") == null) {
      Sys.out("SKIP: brak labwc - pomijam test z prawdziwym kompozytorem\n")
      finish(0)
    }

    newEnv()
    home = Sys.getenv("HOME")
    Fs.remove(shellEnv)
    Sys.setenv("WLR_BACKENDS", "headless")
    Sys.setenv("WLR_LIBINPUT_NO_DEVICES", "1")
    Sys.setenv("WLR_RENDERER", "pixman")
    Sys.setenv("HACKER_MODE_SHELL_BIN", fakeShell)
    Sys.setenv("HACKER_MODE_TEMPLATE_DIR", here + "/labwc")
    Sys.setenv("HACKER_MODE_DBUS_WRAPPED", "1")

    var start = Sys.time()
    rc = Sys.run(command(session, []), 40, false, false)[0]
    var elapsed = Sys.time() - start
    if (rc == 124) fail("sesja nie zakończyła się po wyjściu powłoki (timeout) - labwc --exit nie zadziałał")
    pass("prawdziwy labwc: sesja zakończyła się sama po wyjściu powłoki (%(elapsed)s)")
    check(File.exists(shellEnv), "prawdziwy labwc: powłoka wystartowała",
          "powłoka nigdy nie wystartowała (log: %(home)/.local/state/hacker-mode/compositor.log)")
    check(lines(shellEnv).any {|line| line.startsWith("wayland=") && line.count > "wayland=".count },
          "prawdziwy labwc: powłoka dostała WAYLAND_DISPLAY", "brak WAYLAND_DISPLAY")

    Sys.out("WSZYSTKIE TESTY SESJI PRZESZŁY\n")
    finish(0)
  }
}

// Nieprzechwycony błąd w skrypcie = porażka, ale z posprzątaniem katalogu.
var main = Fiber.new { Test.run() }
main.try()
if (main.error != null) {
  Sys.err("BŁĄD: %(main.error)\n")
  Test.finish(1)
}
