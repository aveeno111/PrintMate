# PrintMate

A native Mac app for printing, scanning and copying, without your printer maker's software.

![The Print screen, with a live preview beside the paper and layout options](docs/print.png)

## What it does

- **Print** PDFs, photos and text files, with an exact preview of every sheet. Choose copies, two-sided, borderless, paper size and type, pages per sheet and page ranges.
- **Scan** from the glass or the feeder. Crop, rotate, clean up and copy text, then save as a searchable PDF, JPEG or PNG.
- **Copy** straight from the scanner to paper.
- **Check** ink, loaded paper and running jobs.

## Download

**[Download the latest version](https://github.com/aveeno111/PrintMate/releases/latest)** (macOS 26 or later, Apple silicon and Intel)

1. Download `PrintMate-1.0.zip` and double-click it to unzip.
2. Drag **PrintMate** into your Applications folder, and open it from there.
3. macOS will say it can't check the app, because it is not signed with a paid Apple Developer account. Click **Done**, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.
4. When macOS asks, allow PrintMate to find devices on your local network. Scanning needs this.

If you would rather not skip that check, you can [build it yourself](#build-it).

## What you need

- macOS 26 or later
- For printing: any printer added in System Settings
- For scanning: a network scanner that supports eSCL (also called AirScan), as most made since about 2015 do. USB-only scanners are not supported.

It has been used with an HP Smart Tank 7600. Other models should work but have not been tried.

## Build it

1. Open `PrintMate.xcodeproj` in Xcode 26 or later.
2. Press Run.
3. When macOS asks, allow PrintMate to find devices on your local network. Scanning needs this.

There are no outside dependencies.

## How it works

Printing goes through CUPS, the macOS print system. The preview and the printed file come from the same layout code, so what you see is what is sent. Scanning talks to the scanner directly over your network. Nothing is sent anywhere else.

Scanned pages are kept in `~/Library/Application Support/PrintMate/Scans` until you delete them in the app.

| Folder | What is in it |
| --- | --- |
| `PrintMate/Services` | Print system, scanner client, page layout, image clean-up, PDF export |
| `PrintMate/Models` | App state for printing, scanning and copying |
| `PrintMate/Views` | Screens |

Debug builds accept two environment variables: `PRINTMATE_TEST_SCANNER` (an eSCL address to use instead of looking for a scanner) and `PRINTMATE_DARK` (forces dark mode).

PrintMate is an independent project and is not affiliated with HP.

## Licence

[MIT](LICENSE)
