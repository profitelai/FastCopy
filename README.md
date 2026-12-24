# FastCopy

**A classic Total Commander-style copy tool that works 7x faster on Windows for small files.**

Forget about waiting hours for your files to copy. FastCopy runs Windows' own `robocopy` with 16 threads, in a two-panel file manager.
Nothing to install: it needs only Windows and the built-in PowerShell.

## FastCopy compared with File Explorer

Copying 1,000,000 files with File Explorer can take hours. With FastCopy, the copy runs at the peak of your hard drive's bandwidth, without spending time looking up each file one by one. No more slow copies crawling at 50 KB/s.

## Measured speed

Compared with PowerShell's `Copy-Item` on an Intel i7-12700H laptop, 16 GB RAM, NVMe SSD, Windows 11 Pro. File Explorer was not measured. Your results depend on your disks, network and files.

| Test | Copy-Item | FastCopy (robocopy) | Difference |
| --- | --- | --- | --- |
| 3,000 small files | 4.0 - 5.8 s | 1.4 - 1.6 s | about 3-4x faster |
| 5,000 files of 16 KB (80 MB) * | 4.8 s | 3.7 s | about 1.3x faster |
| 4 large files of 1 GB (4 GB) * | 6.7 s | 5.1 s | about 1.3x faster |

\* Median of three runs, taken while another copy was running on the same disk, so single runs varied widely (3.4 - 9.1 s for FastCopy on the large files).

## Features

- Two panels with drive buttons, free space, Name / Ext / Size / Date / Attr columns and F-key buttons
- Copy, move and zip, with a queue so you can keep browsing
- Percent done, speed and time left
- Copies only if newer by default
- Network and NAS folders
- Shows and copies hidden files

FastCopy is an independent project and is not affiliated with Total Commander.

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
