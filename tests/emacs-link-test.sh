#!/usr/bin/env bash
# Tests for scripts/emacs-link against tests/fixtures/rex-stub.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LINK="$REPO/scripts/emacs-link"
STUB="$REPO/tests/fixtures/rex-stub"
FAILS=0
PASSES=0

check() { # NAME CONDITION-EXIT-STATUS
    if [[ $2 -eq 0 ]]; then PASSES=$((PASSES + 1)); else FAILS=$((FAILS + 1)); echo "FAIL: $1"; fi
}
# Without -b, Windows' jq ends its lines with CR LF; and Windows has no file
# modes, so the checks of those pass there.
MODES=true
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) MODES=false; jq() { command jq -b "$@"; } ;;
esac
mode_is() { ! $MODES || [[ $(stat -c %a "$1") == "$2" ]]; }  # FILE MODE
has() { grep -qF -- "$2" "$1"; }

setup() {
    T=$(mktemp -d)
    export STUB_DIR="$T/stub" ; mkdir -p "$STUB_DIR"
    : > "$STUB_DIR/calls"
    STATE="$T/state"; FILES="$T/files"
    # Git Bash hands paths to Windows' jq in their Windows form.
    if type -P cygpath >/dev/null; then FILES=$(cygpath -m "$FILES"); fi
    BLOCK="block:x"; RDIR="$STATE/block_x"
}
run() { # args after the global flags; sets OUT ERR RC
    RC=0
    "$LINK" --rex "$STUB" --block "$BLOCK" --state-dir "$STATE" --files-dir "$FILES" "$@" \
        > "$T/out" 2> "$T/err" || RC=$?
    OUT=$(cat "$T/out"); ERR=$(cat "$T/err")
}
record() { # LABEL [UNREACHABLE-SINCE]
    mkdir -p "$RDIR"
    jq -n --arg e "$1" --arg s "${2:-}" \
        '{emacs:$e,token:"tok-"+$e,block:"block:x",accepted_at:1,unreachable_since:(if $s=="" then null else ($s|tonumber) end)}' \
        > "$RDIR/$1.json"
}
done_() { rm -rf "$T"; }

# accept
setup
echo '{"emacs":"emacs-1@h","host":"h"}' > "$STUB_DIR/emacs.link.accept.out"
run accept --emacs emacs-1@h --token secret
check "accept exits 0" $((RC))
check "accept saved token" $(jq -e '.token=="secret" and .emacs=="emacs-1@h" and .block=="block:x"' "$RDIR/emacs-1@h.json" >/dev/null; echo $?)
check "accept record mode 600" $(mode_is "$RDIR/emacs-1@h.json" 600; echo $?)
check "accept dir mode 700" $(mode_is "$RDIR" 700; echo $?)
sep=$'\x1f'
check "accept rex argv" $(has "$STUB_DIR/calls" "-C${sep}emacs-1@h${sep}-b${sep}block:x${sep}do${sep}emacs.link.accept"; echo $?)
check "accept args token" $(jq -e '.token=="secret"' "$STUB_DIR/emacs.link.accept.1.args" >/dev/null; echo $?)
done_

# call context, one record
setup; record emacs-1@h
echo '{"file":"/a/b","line":3}' > "$STUB_DIR/emacs.context.out"
run call context
check "call context exit" $((RC))
check "call context prints result" $(jq -e '.line==3' <<<"$OUT" >/dev/null; echo $?)
check "call context sends record token" $(jq -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.context.1.args" >/dev/null; echo $?)
done_

# k=v and --args
setup; record emacs-1@h
echo '{}' > "$STUB_DIR/emacs.text.out"
run call text scope=line lines=5 --args '{"buffer":"foo"}'
check "k=v and args merged" $(jq -e '.scope=="line" and .lines==5 and .buffer=="foo"' "$STUB_DIR/emacs.text.1.args" >/dev/null; echo $?)
done_

# two records
setup; record emacs-1@h; record emacs-2@h
run call context
check "two records exit 2" $((RC == 2 ? 0 : 1))
check "two records name both" $([[ $ERR == *emacs-1@h* && $ERR == *emacs-2@h* ]]; echo $?)
check "two records hint list and --emacs" $([[ $ERR == *"emacs-link list"*"gone"* && $ERR == *"--emacs LABEL"* ]]; echo $?)
run call --emacs emacs-2@h context
check "--emacs picks one" $((RC))
done_

# no record, no block
setup
run call context
check "no record exit 2" $((RC == 2 ? 0 : 1))
RC=0; "$LINK" --rex "$STUB" --state-dir "$STATE" call context >/dev/null 2>"$T/err" || RC=$?
check "no block exit 2" $(env -u REX_BLOCK bash -c "'$LINK' --rex '$STUB' --state-dir '$STATE' call context >/dev/null 2>&1; [[ \$? -eq 2 ]]"; echo $?)
done_

# files
setup; record emacs-1@h
echo '{"buffer":"b","files":{"content":"hello\nworld\n"}}' > "$STUB_DIR/emacs.content.out"
run call content
path=$(jq -r '.files.content' <<<"$OUT")
check "files path printed" $([[ $path == $FILES/emacs-1@h/content-*-content ]]; echo $?)
check "files content" $([[ -f $path && $(cat "$path") == $'hello\nworld' ]]; echo $?)
check "files dir mode 700" $(mode_is "$FILES" 700 && mode_is "$FILES/emacs-1@h" 700; echo $?)
done_

# files: old deliveries are pruned
setup; record emacs-1@h; record emacs-2@h
mkdir -p "$FILES/emacs-1@h" "$FILES/emacs-2@h"
echo old > "$FILES/emacs-1@h/content-1-content"; touch -d '2 hours ago' "$FILES/emacs-1@h/content-1-content"
echo recent > "$FILES/emacs-1@h/content-2-content"; touch -d '30 minutes ago' "$FILES/emacs-1@h/content-2-content"
echo other > "$FILES/emacs-2@h/content-3-content"; touch -d '2 hours ago' "$FILES/emacs-2@h/content-3-content"
echo '{"files":{"content":"x"}}' > "$STUB_DIR/emacs.content.out"
run call --emacs emacs-1@h content
check "prune exit" $((RC))
check "prune drops files over an hour old" $([[ ! -e $FILES/emacs-1@h/content-1-content ]]; echo $?)
check "prune keeps recent files" $([[ -f $FILES/emacs-1@h/content-2-content ]]; echo $?)
check "prune keeps the new file" $([[ -f $(jq -r .files.content <<<"$OUT") ]]; echo $?)
check "prune leaves other labels" $([[ -f $FILES/emacs-2@h/content-3-content ]]; echo $?)
done_

# paged
setup; record emacs-1@h
full='{"big":"abcdefghijklmnopqrstuvwxyz"}'
printf '%s' "$full" | split -b 12 -d - "$T/p."
n=0; for f in "$T"/p.*; do
    jq -n --arg d "$(base64 -w0 < "$f")" --argjson i $n '{data:$d,index:$i,pages:3}' > "$STUB_DIR/emacs.page.$((n+1)).out"; n=$((n+1))
done
echo '{"paged":{"id":"pg1","pages":3,"bytes":34}}' > "$STUB_DIR/emacs.eval.out"
run call eval expr=x
check "paged exit" $((RC))
check "paged reassembled" $([[ $(jq -c . <<<"$OUT") == "$full" ]]; echo $?)
check "paged three page calls" $([[ $(wc -l < "$STUB_DIR/emacs.page.count") -eq 3 ]]; echo $?)
check "paged args" $(jq -e '.id=="pg1" and .index==2' "$STUB_DIR/emacs.page.3.args" >/dev/null; echo $?)
done_

# staging
setup; record emacs-1@h
head -c 300000 /dev/zero | tr '\0' 'a' > "$T/text"
jq -n --rawfile t "$T/text" '{buffer:"b",tick:7,text:$t}' > "$T/big.json"
echo '{"staged":98304}' > "$STUB_DIR/emacs.stage.out"
echo '{"status":"applied"}' > "$STUB_DIR/emacs.edit.out"
run call edit --args "@$T/big.json"
check "stage exit" $((RC))
check "four stage calls" $([[ $(wc -l < "$STUB_DIR/emacs.stage.count") -eq 4 ]]; echo $?)
check "stage slices" $([[ $(jq -r .data "$STUB_DIR/emacs.stage.1.args" | base64 -d | wc -c) -eq 98304 && $(jq -r .data "$STUB_DIR/emacs.stage.4.args" | base64 -d | wc -c) -eq $((300000 - 3 * 98304)) ]]; echo $?)
sid=$(jq -r .id "$STUB_DIR/emacs.stage.1.args")
check "stage same id and indexes" $([[ $(jq -r .id "$STUB_DIR/emacs.stage.4.args") == "$sid" && $(jq .index "$STUB_DIR/emacs.stage.4.args") -eq 3 ]]; echo $?)
check "edit has staged, no text" $(jq -e --arg s "$sid" '.staged==$s and (has("text")|not) and .tick==7 and .buffer=="b"' "$STUB_DIR/emacs.edit.1.args" >/dev/null; echo $?)
check "edit prints result" $(jq -e '.status=="applied"' <<<"$OUT" >/dev/null; echo $?)
done_

# unreachable
setup; record emacs-1@h
echo 3 > "$STUB_DIR/emacs.context.exit"
echo 'Error: client target "emacs-1@h" not found' > "$STUB_DIR/emacs.context.stderr"
run call context
check "unreachable exit 2" $((RC == 2 ? 0 : 1))
check "unreachable message" $([[ $ERR == *unreachable* ]]; echo $?)
check "unreachable_since set" $(jq -e '.unreachable_since|numbers' "$RDIR/emacs-1@h.json" >/dev/null; echo $?)
check "record kept at first" $([[ -f $RDIR/emacs-1@h.json ]]; echo $?)
record emacs-1@h $(( $(date +%s) - 400 ))
run call context
check "stale unreachable exit 2" $((RC == 2 ? 0 : 1))
check "stale unreachable deleted" $([[ ! -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# closed
setup; record emacs-1@h
echo '{"error":{"code":"link_closed","message":"closed by Emacs"}}' > "$STUB_DIR/emacs.context.out"
run call context
check "link_closed exit 1" $((RC == 1 ? 0 : 1))
check "link_closed deleted" $([[ ! -f $RDIR/emacs-1@h.json ]]; echo $?)
check "link_closed stderr" $([[ $ERR == *link_closed* ]]; echo $?)
done_

# other error
setup; record emacs-1@h
echo '{"error":{"code":"stale_buffer","message":"re-read"}}' > "$STUB_DIR/emacs.edit.out"
run call edit buffer=b
check "error exit 1" $((RC == 1 ? 0 : 1))
check "error stderr" $([[ $ERR == *stale_buffer*re-read* ]]; echo $?)
check "error keeps record" $([[ -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# rex failure
setup; record emacs-1@h
echo 1 > "$STUB_DIR/emacs.context.exit"
echo 'Error: rexel does not offer "emacs.context"' > "$STUB_DIR/emacs.context.stderr"
run call context
check "rex failure exit 2" $((RC == 2 ? 0 : 1))
check "rex failure stderr" $([[ $ERR == *"does not offer"* ]]; echo $?)
done_

# close
setup; record emacs-1@h
echo '{"closed":true}' > "$STUB_DIR/emacs.link.close.out"
run close
check "close exit" $((RC))
check "close called" $(has "$STUB_DIR/calls" "emacs.link.close"; echo $?)
check "close deleted" $([[ ! -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# output shapes
setup; record emacs-1@h
echo '{"performed_by":"emacs-1@h","result":{"line":9}}' > "$STUB_DIR/emacs.context.out"
run call context; wrapped=$OUT
echo '{"line":9}' > "$STUB_DIR/emacs.context.out"
run call context
check "wrapped and bare equal" $([[ $wrapped == "$OUT" && -n $OUT ]]; echo $?)
done_

# list: ok, closed
setup; record emacs-1@h; record emacs-2@h
echo '{"ok":true,"state":"ok"}' > "$STUB_DIR/emacs.link.ping.1.out"
echo '{"error":{"code":"link_closed","message":"closed"}}' > "$STUB_DIR/emacs.link.ping.2.out"
run list
check "list closed exit 1" $((RC == 1 ? 0 : 1))
check "list names" $([[ $OUT == *emacs-1@h*ok* && $OUT == *emacs-2@h*closed* ]]; echo $?)
check "list pruned closed" $([[ -f $RDIR/emacs-1@h.json && ! -f $RDIR/emacs-2@h.json ]]; echo $?)
done_

# list: ok, rex failure
setup; record emacs-1@h; record emacs-2@h
echo '{"ok":true,"state":"ok"}' > "$STUB_DIR/emacs.link.ping.1.out"
echo 1 > "$STUB_DIR/emacs.link.ping.2.exit"
echo 'Error: rexel does not offer "emacs.link.ping"' > "$STUB_DIR/emacs.link.ping.2.stderr"
run list
check "list rex failure exit 1" $((RC == 1 ? 0 : 1))
check "list rex error text" $([[ $OUT == *"emacs-2@h  rex error: Error: rexel does not offer"* && $OUT == *"emacs-1@h  ok"* ]]; echo $?)
check "list rex failure keeps record" $([[ -f $RDIR/emacs-2@h.json ]]; echo $?)
done_

# list: unreachable, and all ok
setup; record emacs-1@h
echo 3 > "$STUB_DIR/emacs.link.ping.exit"
run list
check "list unreachable" $([[ $RC -eq 1 && $OUT == *"emacs-1@h  unreachable" ]]; echo $?)
rm "$STUB_DIR/emacs.link.ping.exit"
echo '{"ok":true,"state":"ok"}' > "$STUB_DIR/emacs.link.ping.out"
record emacs-2@h
run list
check "list all ok exit 0" $((RC))
check "list all ok lines" $([[ $OUT == *"emacs-1@h  ok"* && $OUT == *"emacs-2@h  ok"* ]]; echo $?)
done_

# list: no links
setup
run list
check "list none exit 0" $((RC))
done_

# close: other error keeps record
setup; record emacs-1@h
echo '{"error":{"code":"bad_args","message":"nope"}}' > "$STUB_DIR/emacs.link.close.out"
run close
check "close bad_args exit 1" $((RC == 1 ? 0 : 1))
check "close bad_args keeps record" $([[ -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# close: link_closed deletes
setup; record emacs-1@h
echo '{"error":{"code":"link_closed","message":"gone"}}' > "$STUB_DIR/emacs.link.close.out"
run close
check "close link_closed exit 1" $((RC == 1 ? 0 : 1))
check "close link_closed deletes" $([[ ! -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# close: unreachable keeps record
setup; record emacs-1@h
echo 3 > "$STUB_DIR/emacs.link.close.exit"
run close
check "close unreachable exit 2, record kept" $([[ $RC -eq 2 && -f $RDIR/emacs-1@h.json ]]; echo $?)
done_

# help
setup; record emacs-1@h
cat > "$STUB_DIR/actions.out" <<'JSON'
{"actions":[
{"name":"emacs.context","description":"where Jim is","args":{}},
{"name":"emacs.text","description":"Text of a scope","args":{"type":"object","properties":{"buffer":{"type":"string","description":"Buffer name or file path"},"scope":{"type":"string","enum":["line","paragraph","nearby"]},"lines":{"type":"integer"},"token":{"type":"string"}},"required":["token","scope"]}}]}
JSON
run help
check "help usage" $([[ $OUT == *Usage* ]]; echo $?)
check "help actions" $([[ $OUT == *emacs.context*"where Jim is"* ]]; echo $?)
check "help required enum arg" $([[ $OUT == *$'\n'"      scope (required)  one of line|paragraph|nearby"$'\n'* ]]; echo $?)
check "help described arg" $([[ $OUT == *$'\n'"      buffer  string  Buffer name or file path"$'\n'* ]]; echo $?)
check "help plain arg" $([[ $OUT == *$'\n'"      lines  integer" ]]; echo $?)
check "help hides token" $([[ $OUT != *"      token"* ]]; echo $?)
check "help no-arg action" $([[ $OUT == *"emacs.context  where Jim is"$'\n'*"emacs.text"* ]]; echo $?)
check "help rex argv" $(has "$STUB_DIR/calls" "-C${sep}emacs-1@h${sep}actions${sep}--json"; echo $?)
done_

# labels: only letters, digits, '.', '_', '@' and '-', not starting with '.'
setup; record emacs-1@h
for bad in '../evil' '..' 'a b' "x'y" 'a/b' 'x;y' '$(id)'; do
    : > "$STUB_DIR/calls"
    run accept --emacs "$bad" --token tok
    check "accept refuses label $bad" $([[ $RC -eq 2 && $ERR == *label* && ! -s $STUB_DIR/calls ]]; echo $?)
    run call --emacs "$bad" context
    check "call refuses label $bad" $([[ $RC -eq 2 && $ERR == *label* && ! -s $STUB_DIR/calls ]]; echo $?)
    run close --emacs "$bad"
    check "close refuses label $bad" $([[ $RC -eq 2 && $ERR == *label* && ! -s $STUB_DIR/calls ]]; echo $?)
    run help --emacs "$bad"
    check "help refuses label $bad" $([[ $RC -eq 2 && $ERR == *label* && ! -s $STUB_DIR/calls ]]; echo $?)
done
check "no record outside the block dir" $([[ ! -e $STATE/evil.json && ! -e $STATE/block_x/..json ]]; echo $?)
echo '{"emacs":"emacs-7@host.lan"}' > "$STUB_DIR/emacs.link.accept.out"
run accept --emacs emacs-7@host.lan --token tok
check "accept takes a dotted host label" $((RC))
done_

# the token never reaches jq's argv
setup; record emacs-1@h
REALJQ=$(type -P jq)
mkdir -p "$T/bin"
cat > "$T/bin/jq" <<SHIM
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$T/jq-argv"
exec "$REALJQ" "\$@"
SHIM
chmod +x "$T/bin/jq"; : > "$T/jq-argv"
OLDPATH=$PATH; PATH="$T/bin:$PATH"
echo '{"emacs":"emacs-2@h"}' > "$STUB_DIR/emacs.link.accept.out"
run accept --emacs emacs-2@h --token sekrit-accept-token
check "argv: accept exit" $((RC))
echo '{"line":1}' > "$STUB_DIR/emacs.context.out"
run call --emacs emacs-1@h context
check "argv: call exit" $((RC))
printf '%s' '{"big":"abcdefghijklmnopqrstuvwxyz"}' | split -b 12 -d - "$T/p."
n=0; for f in "$T"/p.*; do
    "$REALJQ" -n --arg d "$(base64 -w0 < "$f")" --argjson i $n '{data:$d,index:$i,pages:3}' > "$STUB_DIR/emacs.page.$((n+1)).out"; n=$((n+1))
done
echo '{"paged":{"id":"pg1","pages":3,"bytes":34}}' > "$STUB_DIR/emacs.eval.out"
run call --emacs emacs-1@h eval expr=x
check "argv: paged exit" $((RC))
head -c 300000 /dev/zero | tr '\0' 'a' > "$T/text"
"$REALJQ" -n --rawfile t "$T/text" '{buffer:"b",tick:7,text:$t}' > "$T/big.json"
echo '{"staged":98304}' > "$STUB_DIR/emacs.stage.out"
echo '{"status":"applied"}' > "$STUB_DIR/emacs.edit.out"
run call --emacs emacs-1@h edit --args "@$T/big.json"
check "argv: staged exit" $((RC))
echo '{"ok":true,"state":"ok"}' > "$STUB_DIR/emacs.link.ping.out"
run list
check "argv: list exit" $((RC))
echo '{"closed":true}' > "$STUB_DIR/emacs.link.close.out"
run close --emacs emacs-1@h
check "argv: close exit" $((RC))
PATH=$OLDPATH
check "argv: jq was called" $([[ -s $T/jq-argv ]]; echo $?)
check "argv: no record token" $(! grep -qF tok-emacs-1@h "$T/jq-argv"; echo $?)
check "argv: no accepted token" $(! grep -qF sekrit-accept-token "$T/jq-argv"; echo $?)
check "argv: accept record keeps token" $("$REALJQ" -e '.token=="sekrit-accept-token"' "$RDIR/emacs-2@h.json" >/dev/null; echo $?)
check "argv: tokens still sent" $("$REALJQ" -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.context.1.args" >/dev/null && "$REALJQ" -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.page.3.args" >/dev/null && "$REALJQ" -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.stage.2.args" >/dev/null && "$REALJQ" -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.edit.1.args" >/dev/null && "$REALJQ" -e '.token=="sekrit-accept-token"' "$STUB_DIR/emacs.link.accept.1.args" >/dev/null && "$REALJQ" -e '.token=="tok-emacs-1@h"' "$STUB_DIR/emacs.link.close.1.args" >/dev/null; echo $?)
done_

# --argv-stdin
setup; record emacs-1@h
echo '{}' > "$STUB_DIR/emacs.eval.out"
LISP="(list 'a \"b \\\\ ❯\" '(@x [0-9]* %PATH% \$HOME))"
RC=0; printf '%s\0' call --emacs emacs-1@h eval "expr=$LISP" empty= | base64 \
    | "$LINK" --rex "$STUB" --block "$BLOCK" --state-dir "$STATE" --argv-stdin > "$T/out" 2> "$T/err" || RC=$?
check "argv-stdin exit" $((RC))
check "argv-stdin arguments arrive unchanged" $(jq -e --arg l "$LISP" '.expr==$l and .empty==""' "$STUB_DIR/emacs.eval.1.args" >/dev/null; echo $?)
RC=0; printf '' | "$LINK" --argv-stdin > "$T/out" 2> "$T/err" || RC=$?
check "argv-stdin without arguments is a usage error" $([[ $RC -eq 2 ]] && has "$T/err" "Usage:"; echo $?)
done_

# the PowerShell wrapper, on Windows
if type -P cygpath >/dev/null; then
    for ps in pwsh powershell; do
        type -P "$ps" >/dev/null || continue
        setup; record emacs-1@h
        echo '{"value":"é❯"}' > "$STUB_DIR/emacs.eval.out"
        RC=0; "$ps" -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$LINK.ps1")" \
            --rex "$STUB" --block "$BLOCK" --state-dir "$(cygpath -m "$STATE")" call eval "expr=$LISP" \
            > "$T/out" 2> "$T/err" || RC=$?
        check "$ps: exit" $((RC))
        check "$ps: arguments arrive unchanged" $(jq -e --arg l "$LISP" '.expr==$l' "$STUB_DIR/emacs.eval.1.args" >/dev/null; echo $?)
        check "$ps: prints the result" $(jq -e '.value=="é❯"' "$T/out" >/dev/null; echo $?)
        echo '{"error":{"code":"eval_error","message":"boom"}}' > "$STUB_DIR/emacs.eval.out"
        RC=0; "$ps" -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$LINK.ps1")" \
            --rex "$STUB" --block "$BLOCK" --state-dir "$(cygpath -m "$STATE")" call eval expr=x \
            > "$T/out" 2> "$T/err" || RC=$?
        check "$ps: exit status of an action error" $((RC == 1 ? 0 : 1))
        check "$ps: error message" $(has "$T/err" "eval_error: boom"; echo $?)
        done_
    done
fi

# --install
setup
if HOME="$T" "$LINK" --install > "$T/out" 2> "$T/err"; then
    check "install links the script" $([[ $(realpath "$T/.local/bin/emacs-link") == "$(realpath "$LINK")" ]]; echo $?)
    HOME="$T" "$LINK" --install > "$T/out" 2> "$T/err"
    check "install again says so" $(has "$T/out" "Already installed"; echo $?)
    if type -P cygpath >/dev/null; then
        check "install links the PowerShell wrapper" $([[ $(realpath "$T/.local/bin/emacs-link.ps1") == "$(realpath "$LINK.ps1")" ]]; echo $?)
    else
        check "install links no PowerShell wrapper" $([[ ! -e $T/.local/bin/emacs-link.ps1 ]]; echo $?)
    fi
    rm "$T/.local/bin/emacs-link"; echo mine > "$T/.local/bin/emacs-link"
    RC=0; HOME="$T" "$LINK" --install > "$T/out" 2> "$T/err" || RC=$?
    check "install leaves a file that is no link" $([[ $RC -eq 2 && $(cat "$T/.local/bin/emacs-link") == mine ]]; echo $?)
else
    echo "emacs-link-test: --install not tested: $(head -n1 "$T/err")"
fi
done_

echo "emacs-link-test: $PASSES passed, $FAILS failed"
[[ $FAILS -eq 0 ]]
