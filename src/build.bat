@echo off
rem ==========================================================================
rem  build.bat - 编译全部 Delphi 程序 (Delphi 12 / Studio 23.0, 命令行即可)
rem  用法:  build.bat [test^|gtp^|train^|gui^|net^|all]
rem  产物统一复制到 ..\bin
rem ==========================================================================
setlocal enabledelayedexpansion
set BDS=C:\Program Files (x86)\Embarcadero\Studio\23.0
set LIB32=%BDS%\lib\win32\release
set LIB64=%BDS%\lib\win64\release
set NSS=System;System.Win;Data;Datasnap;Web;Soap;Xml;Vcl;Vcl.Imaging;Vcl.Touch;Vcl.Samples;Vcl.Shell;Winapi
if not exist dcu mkdir dcu

set COMMON=-Q -B -U"%LIB32%" -I"%LIB32%" -NS"%NSS%" -NUdcu
set COMMON64=-Q -B -U"%LIB64%" -I"%LIB64%" -NS"%NSS%" -NUdcu

set WHAT=%1
if "%WHAT%"=="" set WHAT=all
if /I "%WHAT%"=="test"  goto test
if /I "%WHAT%"=="gtp"   goto gtp
if /I "%WHAT%"=="train" goto train
if /I "%WHAT%"=="gui"   goto gui
if /I "%WHAT%"=="net"   goto net
goto all

:test
"%BDS%\bin\dcc32.exe" %COMMON% GoTest.dpr
if errorlevel 1 goto fail
goto done

:gtp
"%BDS%\bin\dcc32.exe" %COMMON% GoGTP.dpr
if errorlevel 1 goto fail
goto done

:train
"%BDS%\bin\dcc64.exe" %COMMON64% GoTrain.dpr
if errorlevel 1 goto fail
goto done

:net
"%BDS%\bin\dcc32.exe" %COMMON% GoNetTest.dpr
if errorlevel 1 goto fail
goto done

:gui
"%BDS%\bin\dcc32.exe" %COMMON% GoDelphi.dpr
if errorlevel 1 goto fail
goto done

:all
call :build1 GoTest.dpr      || goto fail
call :build1 GoNetTest.dpr   || goto fail
call :build1 GoStrength.dpr  || goto fail
call :build1 GoLadder.dpr    || goto fail
call :build1 GtpTest.dpr     || goto fail
call :build1 GoGTP.dpr       || goto fail
call :build1 GoDelphi.dpr    || goto fail
call :build2 GoTrain.dpr     || goto fail
call :build1 GoBench.dpr     || goto fail
call :build1 GoDebug.dpr     || goto fail
goto done

:build1
"%BDS%\bin\dcc32.exe" %COMMON% %1
exit /b %errorlevel%

:build2
"%BDS%\bin\dcc64.exe" %COMMON64% %1
exit /b %errorlevel%

:fail
echo.
echo *** BUILD FAILED ***
exit /b 1

:done
if not exist ..\bin mkdir ..\bin
copy /y *.exe ..\bin\ >nul
rem 程序还开着时 copy 会失败, 不能静默通过
for %%f in (*.exe) do (
  if not exist "..\bin\%%f" goto copyfail
  fc /b "%%f" "..\bin\%%f" >nul 2>&1 || goto copyfail
)
echo.
echo Build OK -^> ..\bin
goto :eof

:copyfail
echo.
echo *** COPY FAILED *** 有程序正在运行, 关掉再编译
exit /b 1
