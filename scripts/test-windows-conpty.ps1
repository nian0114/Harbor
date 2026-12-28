param([string]$Compiler = 'gcc')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$build = Join-Path ([IO.Path]::GetTempPath()) ('harbor-conpty-' + [guid]::NewGuid())
New-Item -ItemType Directory $build | Out-Null
try {
    $exe = Join-Path $build 'test-conpty.exe'
    & $Compiler -std=c11 -Wall -Wextra -D_WIN32_WINNT=0x0A00 -DUNICODE -D_UNICODE `
        "-I$root/windows/include" "$root/windows/src/pty.c" "$root/windows/tests/test-conpty.c" -o $exe
    if ($LASTEXITCODE -ne 0) { throw 'ConPTY smoke-test compilation failed' }
    $report = Join-Path $build 'result.txt'
    $process = Start-Process $exe -ArgumentList $report -PassThru
    if (!$process.WaitForExit(20000)) {
        $process.Kill()
        throw 'ConPTY smoke test timed out'
    }
    if (Test-Path $report) { Get-Content $report }
    if ($process.ExitCode -ne 0) { throw "ConPTY smoke test failed: $($process.ExitCode)" }
} finally {
    Remove-Item -Recurse -Force $build
}
