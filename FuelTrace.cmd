@echo off
start "FuelTrace" powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "%~dp0script\Start-FuelTrace.ps1"
