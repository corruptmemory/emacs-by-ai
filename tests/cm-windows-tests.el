;;; cm-windows-tests.el --- Tests for cm-windows.el  -*- lexical-binding: t; -*-
;;; Code:

(require 'ert)
(require 'cm-windows)

(ert-deftest cm/windows-path-with-first-puts-dirs-first ()
  (should (equal (cm/windows-path-with-first
                  "C:\\Windows\\system32;C:\\Go\\bin" '("C:/Git/usr/bin"))
                 "C:\\Git\\usr\\bin;C:\\Windows\\system32;C:\\Go\\bin")))

(ert-deftest cm/windows-path-with-first-moves-a-dir-already-there ()
  "A folder already on the path moves, whatever its case, slashes or ending."
  (should (equal (cm/windows-path-with-first
                  "C:\\Windows;c:\\git\\USR\\bin\;;C:\\Go" '("C:/Git/usr/bin"))
                 "C:\\Git\\usr\\bin;C:\\Windows;C:\\Go")))

(ert-deftest cm/windows-path-with-first-keeps-the-order-of-dirs ()
  (should (equal (cm/windows-path-with-first "C:\\a" '("C:/ssh" "C:/unix"))
                 "C:\\ssh;C:\\unix;C:\\a")))

(ert-deftest cm/windows-grammar-script-builds-c-and-c++-scanners ()
  (let ((c (cm/windows--grammar-script "C:/VS/vcvars64.bat" "x.dll" '("parser.c" "scanner.c")))
        (c++ (cm/windows--grammar-script "C:/VS/vcvars64.bat" "x.dll" '("parser.c" "scanner.cc"))))
    (should (string-search "call \"C:\\VS\\vcvars64.bat\"" c))
    (should (string-search "/Tcparser.c /Tcscanner.c" c))
    (should (string-search "/Tcparser.c /Tpscanner.cc" c++))
    (should (string-search "/Fe:x.dll" c))))

(ert-deftest cm/windows-unix-path-drops-the-colon ()
  (skip-unless (eq system-type 'windows-nt))
  (should (equal (cm/windows-unix-path "C:/Program Files/x") "/c/Program Files/x"))
  (should (equal (cm/windows-unix-path "d:\\projects\\y") "/d/projects/y")))

(ert-deftest cm/windows-truncate-keeps-short-text ()
  (should (equal (cm/windows--truncate "abc" 5) "abc"))
  (should (equal (length (cm/windows--truncate (make-string 100 ?x) 63)) 63)))

(provide 'cm-windows-tests)
;;; cm-windows-tests.el ends here
