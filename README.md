# <img src="Images/parcel.png" alt="" width="38" height="38" align="absmiddle"> Parcel

Parcel puts a folder on a computer you already reach over SSH, then lets you fill it from your Mac or iPhone. Drop a file, choose a photo, or paste a note. Open that folder later to look inside it, download a file or a folder, or delete it.

The folder is named Parcel and lives in the computer's home directory. A password is used once to install a login key and is not saved. Later sends use the key. Nothing leaves your Mac or iPhone except the SSH connection to the computer you added.

<img src="Images/devices.png" width="720" alt="Parcel showing three computers on the All devices screen">

## What you can do with it

- Drop files on the Mac, choose files, or paste a note. The menu bar can send the clipboard as a note, and it shows how far a transfer has gone. On iPhone, choose a file or a photo, or send from the share sheet.
- A send or a download shows a percent while it moves. One transfer runs at a time. Stop ends it.
- Ask once before a send. If that name is already in the folder, choose Replace or Skip Those.
- See every computer on All devices, then open one and see its folder: name, size, and date, newest first. Search filters that list as you type, and Done closes the keyboard. Drag a computer to put the list in the order you want. Open a folder inside it.
- Look at a file without saving it as a download. Done closes the preview. Download a file, or a whole folder. On the Mac, drag a file out to the Desktop. A folder is packed for the transfer and saved as a folder. That packed copy is not left on the computer. Rename or delete asks first.
- Unzip an archive in the folder. If the computer does not have unzip, Parcel can install it. The password is used once and is not saved.
- Leave the window closed. The menu bar is still there. Quit is what actually quits. Settings can hide the menu bar icon.
- On the Mac, Parcel checks for an update when it opens, and once a day if it stays open. When one is available, Update appears on the title bar and in Settings.
- Use the same folder on iPhone. The phone keeps its own list and its own key. Copy the computer from the Mac and paste it on the phone, then type the password there. Keep the app open until the send finishes. Downloads go to Files.

## Download

The Mac app needs macOS 14 or later. Download [Parcel 1.6](https://github.com/gabeisaac/Parcel/releases/latest), unzip it, and move `Parcel.app` to Applications. The app is ad-hoc signed.

The iPhone app needs iOS 17 or later. Install Parcel 1.6 from [Shrimpweb Repo](https://shrimpweb.com/altstore/) with AltStore or SideStore:

- [Add to AltStore](altstore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)
- [Add to SideStore](sidestore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)

The phone has to be on a network that can reach the computer before Pair will work. Keep Parcel open while a send is running.

## Add a computer

Add a computer and choose Pair. Parcel creates the folder. You can rename it in Settings. Renaming leaves the old folder where it is.

<img src="Images/folder.png" width="720" alt="The Parcel folder on one computer, with files to view, download, or delete">

Right-click a computer for settings and remove. Removing a computer can also delete the login key Parcel installed on it. The folder and the files on the computer stay. The key on this Mac stays.

One transfer runs at a time. Stop ends it. A stopped download does not leave a partial file.

Appearance follows the Mac, or you can choose Light or Dark in Settings.

## Build and run

Open `Parcel.xcodeproj` in Xcode 16 or later, or from the `Parcel` directory:

```sh
xcodebuild -project Parcel.xcodeproj -scheme Parcel -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/Parcel.app
```

Run the tests:

```sh
swift test
```

`xcodebuild` comes with the full Xcode app. If `xcode-select -p` points at Command Line Tools only, point it at Xcode:

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

The same sources are also a Swift package. With a Swift 6 toolchain, `swift test` builds `ParcelCore` and the tests. Use the Xcode build when you want the app, the icon, and the menu bar item.

The iPhone app is the ParcelPhone scheme. Plug in an iPhone, set the team to your Apple ID, and turn on Automatically manage signing for that target. A free Apple ID install lasts about a week. The phone's list is separate from the Mac's, so add the computer again there.

`ParcelCore` is the shared part: the folder rules, the saved list, and the login key. A password is never stored. Pairing uses it once to install the login key.

All rights reserved. You can read this source and use the apps yourself. Selling Parcel, or a product that includes this source, needs permission from Gabe Isaac. See `LICENSE`.
