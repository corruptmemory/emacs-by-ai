# emacs-link for PowerShell, which cannot run the bash script beside this file
# itself. This one runs it in Git Bash. Git Bash would change the quotes,
# backslashes and leading @ in the arguments of a Windows program, so they
# travel over stdin, in base64.

if (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine('emacs-link: git is not on the PATH, so there is no Git Bash to run in')
    exit 2
}
$bash = Join-Path (git --exec-path) '..\..\..\bin\bash.exe'
$argv = -join ($args | ForEach-Object { ($_ -join ',') + "`0" })
$encoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($argv)) |
        & $bash "$PSScriptRoot/emacs-link" --argv-stdin
} finally {
    [Console]::OutputEncoding = $encoding
}
exit $LASTEXITCODE
