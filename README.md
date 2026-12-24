# FastCopy

**10x faster file copying in Windows.** A small tool for copying folders quickly, using `robocopy` with 16 threads.
Nothing to install: it needs only Windows and the built-in PowerShell.

## Window

Double-click `FastCopy.bat`. You get two folder panes side by side.

- **Open a folder:** double-click it or press Enter. **Up**, Backspace or `[..]` goes back.
- **Select:** tick the boxes, or highlight with Ctrl/Shift-click. Insert ticks and moves down.
- **F5 Copy / F6 Move:** sends the selection from the active pane (blue path) to the other pane. You are asked to confirm first.
- **F7** new folder, **F2** refresh, **Tab** switches panes, **Esc** cancels the running and waiting transfers.
- **Queue:** keep browsing while a transfer runs. Another Copy or Move waits its turn; double-click a waiting one to remove it.
- **Keep newer files at destination** does not overwrite a file with an older one.
- **Mirror folders on copy** deletes files in the destination folder that are not in the source.
- **Write log file** writes to the `logs` folder.

## Command line

```powershell
powershell -ExecutionPolicy Bypass -File .\fastcopy.ps1 -Source "C:\data" -Destination "F:\data"
```
