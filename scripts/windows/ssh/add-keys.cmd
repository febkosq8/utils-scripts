@echo off
rem Usage examples for downloading and running the current main-branch version are in README.md.
setlocal EnableExtensions DisableDelayedExpansion

set "keysUrl=https://raw.githubusercontent.com/febkosq8/utils-scripts/main/common/ssh-keys.pub"
set "sshDirectory=%USERPROFILE%\.ssh"
set "authorizedKeys=%sshDirectory%\authorized_keys"
set "added=0"
set "found=0"
set "errorMessage="
set "downloadFile="
set "outputFile="

if not defined USERPROFILE (
    set "errorMessage=USERPROFILE is not defined."
    goto fail
)

where curl.exe >nul 2>&1
if errorlevel 1 (
    set "errorMessage=curl.exe is required but was not found on PATH."
    goto fail
)

:choose_download
set "downloadFile=%TEMP%\febkosq8-ssh-keys-%RANDOM%-%RANDOM%.tmp"
if exist "%downloadFile%" goto choose_download

echo Downloading Febkosq8 public SSH keys.
curl.exe --fail --silent --show-error --location --output "%downloadFile%" "%keysUrl%"
if errorlevel 1 (
    set "errorMessage=Could not download the public keys."
    goto fail
)

for %%F in ("%downloadFile%") do if %%~zF EQU 0 (
    set "errorMessage=The downloaded public-key file is empty."
    goto fail
)

if not exist "%sshDirectory%" mkdir "%sshDirectory%"
if errorlevel 1 (
    set "errorMessage=Could not create the SSH directory."
    goto fail
)

:choose_output
set "outputFile=%sshDirectory%\.authorized_keys.%RANDOM%-%RANDOM%.tmp"
if exist "%outputFile%" goto choose_output

if exist "%authorizedKeys%" (
    copy /b /y "%authorizedKeys%" "%outputFile%" >nul
    if errorlevel 1 (
        set "errorMessage=Could not prepare authorized_keys for updating."
        goto fail
    )
    for %%F in ("%authorizedKeys%") do if %%~zF GTR 0 >>"%outputFile%" echo(
) else (
    type nul >"%outputFile%"
    if errorlevel 1 (
        set "errorMessage=Could not create a temporary authorized_keys file."
        goto fail
    )
)

for /f "usebackq tokens=1,2" %%A in ("%downloadFile%") do (
    echo(%%A| findstr /i /b /c:"ssh-" /c:"ecdsa-" /c:"sk-" >nul
    if not errorlevel 1 (
        set /a found+=1
        findstr /l /c:"%%A %%B" "%outputFile%" >nul 2>&1
        if errorlevel 1 (
            ver >nul
            >>"%outputFile%" echo(%%A %%B
            if errorlevel 1 (
                set "errorMessage=Could not write a public key."
                goto fail
            )
            set /a added+=1
        )
    )
)

if "%found%"=="0" (
    set "errorMessage=The downloaded file contains no recognized SSH public keys."
    goto fail
)

move /y "%outputFile%" "%authorizedKeys%" >nul
if errorlevel 1 (
    set "errorMessage=Could not update authorized_keys."
    goto fail
)

del /q "%downloadFile%" >nul 2>&1
echo Finished: added %added% key^(s^); existing keys were left unchanged.
exit /b 0

:fail
if defined downloadFile if exist "%downloadFile%" del /q "%downloadFile%" >nul 2>&1
if defined outputFile if exist "%outputFile%" del /q "%outputFile%" >nul 2>&1
echo ERROR: %errorMessage% 1>&2
exit /b 1
