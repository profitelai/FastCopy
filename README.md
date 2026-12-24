# FastCopy

**10x faster file copying in Windows.** A small tool for copying folders quickly, using `robocopy` with 16 threads.
Nothing to install: it needs only Windows and the built-in PowerShell.

## Window

Double-click `FastCopy.bat`, pick the source (left) and destination (right), then press COPY.

- **Mirror** deletes files in the destination that are not in the source.
- **Incremental** skips source files that are older than the destination copy.
- **Create log file** writes to the `logs` folder.

## Command line

```powershell
powershell -ExecutionPolicy Bypass -File .\fastcopy.ps1 -Source "C:\data" -Destination "F:\data"
```
