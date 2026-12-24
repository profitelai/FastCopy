# FastCopy

**10x faster file copying in Windows.** A small tool for copying folders quickly, using `robocopy` with 16 threads.
Nothing to install: it needs only Windows and the built-in PowerShell.

## Window

Double-click `FastCopy.bat`. You get a classic two-panel file manager layout with drive buttons, free space and function keys.

- **Open a folder:** double-click it or press Enter. Backspace or `[..]` goes back.
- **Select:** tick the boxes or right-click (ticked items turn red), or highlight with Ctrl/Shift-click. Insert ticks and moves down.
- **F5 Copy / F6 Move:** sends the selection from the active pane (blue path) to the other pane. Move asks you to confirm first.
- **F7** new folder, **F2** refresh, **Tab** switches panes, **Esc** cancels the running and waiting transfers.
- **Queue:** keep browsing while a transfer runs. Another Copy or Move waits its turn; double-click a waiting one to remove it.
- **Copy only if newer** (on by default): an older file never replaces a newer one, and Copy does not ask first. Move and Mirror still ask.
- **F9 Zip:** zips the selection into the other pane's folder, using fast compression. It never overwrites an existing zip.
- **Network and NAS:** press the `\\` button (or Net menu) and type `\\MYNAS` to see its shares, or map a drive and press F2. Sign-in is handled by Windows.
- **Progress:** percent done, average speed and an estimate of the time left.
- **Mirror folders on copy** deletes files in the destination folder that are not in the source.
- **Write log file** writes to the `logs` folder.

## Command line

```powershell
powershell -ExecutionPolicy Bypass -File .\fastcopy.ps1 -Source "C:\data" -Destination "F:\data"
```
