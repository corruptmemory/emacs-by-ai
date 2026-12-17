#!/usr/bin/env bash
# Run every ERT suite under tests/ in batch.
set -euo pipefail
# In Git Bash, `pwd -W' gives D:/..., which Emacs can read; elsewhere it fails.
REPO="$(cd "$(dirname "$0")/.." && { pwd -W 2>/dev/null || pwd; })"
rc=0
emacs -batch -Q \
  --eval "(progn
            (add-to-list 'load-path \"$REPO\")
            (let ((b \"$REPO/straight/build\"))
              (when (file-directory-p b)
                (dolist (d (directory-files b t \"^[^.]\"))
                  (when (file-directory-p d) (add-to-list 'load-path d))))))" \
  -l ert \
  --eval "(dolist (f (directory-files \"$REPO/tests\" t \"-tests\\\\.el\\\\'\"))
            (load f nil t))" \
  -f ert-run-tests-batch-and-exit || rc=$?
bash "$REPO/tests/emacs-link-test.sh" || rc=$?
exit "$rc"
