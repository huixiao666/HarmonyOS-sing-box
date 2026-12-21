@echo off
rem ---------------------------------------------------------------------------
rem  DevEco command-line wrapper for this project.
rem  Standard DevEco projects ship hvigorw.bat in the project root; this one was
rem  built from the command line only, so the IDE's hvigorw.bat has to be
rem  located first. DevEco is installed on E: on this machine, where generic
rem  discovery (DEVECO_STUDIO_HOME / Program Files on C:) does not look.
rem  Same variables as build.ps1 sets before calling hvigorw.
rem ---------------------------------------------------------------------------
setlocal
if not defined DEVECO_HOME set "DEVECO_HOME=E:\Program Files\Huawei\DevEco Studio"
if not exist "%DEVECO_HOME%\tools\hvigor\bin\hvigorw.bat" (
  echo [hvigorw.bat] DevEco Studio not found at "%DEVECO_HOME%" 1>&2
  exit /b 1
)
set "DEVECO_SDK_HOME=%DEVECO_HOME%\sdk"
set "JAVA_HOME=%DEVECO_HOME%\jbr"
set "PATH=%JAVA_HOME%\bin;%DEVECO_HOME%\tools\node;%PATH%"
call "%DEVECO_HOME%\tools\hvigor\bin\hvigorw.bat" %*
exit /b %ERRORLEVEL%
