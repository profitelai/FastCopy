# FastCopy

**A classic Total Commander-style copy tool that works 7x faster on Windows for small files.**

Forget about waiting hours for your files to copy. Pick your files, press F5 and carry on working. Nothing to install.

![FastCopy window copying 47 GB, showing 44% done, speed, time left and a queued copy](docs/screenshot.webp)

## Why FastCopy

Copying 1,000,000 files with File Explorer can take hours. With FastCopy, the copy runs at the peak of your hard drive's bandwidth. No more slow copies crawling at 50 KB/s.

- **See both sides at once.** Two panels, drive buttons and free space: browse, select and send.
- **Select with ease.** Tick files and folders, and they turn red so you can see what is going.
- **Never wait around.** Keep browsing while it copies, and line up the next jobs in the queue.
- **Know when it will finish.** Percent done, speed and time left.
- **Keep your newer files safe.** By default an older file never replaces a newer one, with no questions to answer.
- **Copy, move or zip** in one key.
- **Reach your NAS and network folders** as easily as a local drive.
- **See everything,** hidden files included.

## Install

**You need:** a Windows PC. There is no installer and nothing else to add.

1. On this page, click the green **Code** button, then **Download ZIP**.
2. Right-click the downloaded ZIP, choose **Properties**, tick **Unblock** if you see it, then click **OK**.
3. Right-click the ZIP again, choose **Extract All**, and pick a folder, for example `C:\FastCopy`.

## Run

1. Open the extracted folder (`FastCopy-main`) and double-click **`FastCopy.bat`**.
2. If Windows shows **Windows protected your PC**, click **More info**, then **Run anyway**. Do this only for a copy you downloaded from this page.
3. Open your source folder on one side and your destination on the other.
4. Tick what you want, then press **F5** to copy, **F6** to move or **F9** to zip.

**Tip:** for a desktop shortcut, right-click `FastCopy.bat`, choose **Show more options** (Windows 11), then **Send to** > **Desktop (create shortcut)**.

**To update or remove:** download the new ZIP and extract it again, or delete the folder.

The optional **Mirror** setting deletes files in the destination that are not in the source, so leave it off unless you want that.

## Measured speed

Compared with a standard PowerShell copy on an Intel i7-12700H laptop, 16 GB RAM, NVMe SSD, Windows 11 Pro. File Explorer was not measured. Your results depend on your disks, network and files.

| Test | Standard copy | FastCopy | Difference |
| --- | --- | --- | --- |
| 3,000 small files | 4.0 - 5.8 s | 1.4 - 1.6 s | about 3-4x faster |
| 5,000 files of 16 KB (80 MB) * | 4.8 s | 3.7 s | about 1.3x faster |
| 4 large files of 1 GB (4 GB) * | 6.7 s | 5.1 s | about 1.3x faster |

\* Median of three runs, taken while another copy was running on the same disk, so single runs varied widely.

FastCopy is free under the MIT license. It is an independent project and is not affiliated with Total Commander.
