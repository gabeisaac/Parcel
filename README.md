# <img src="Images/parcel.png" alt="" width="38" height="38" align="absmiddle"> Parcel

Parcel sends a file, a photo, or a note into one folder on a computer you already reach over SSH. Open that folder to see what is there, look at a file, download it, or delete it.

The folder is named Parcel and lives in the computer's home directory. You can rename it in Settings. A password is used once to install a login key and is not saved. The computer list stays on that Mac or that iPhone.

## What you can do with it

- Drop files on the Mac, choose files, or paste a note. The menu bar can send the clipboard as a note. On iPhone, choose a file or a photo.
- Ask once before a send. If that name is already in the folder, choose Replace or Skip Those.
- See the folder as a list: name, size, and date, newest first. The list refreshes when you open the computer and after a send.
- Look at a file without saving it as a download. Download asks where to save it. Delete asks, then removes the file from the computer.
- See every computer on All devices, then open one.
- Close the window and leave Parcel running. Quit is what quits. Settings can hide the menu bar icon.
- Use the same send on iPhone. The phone keeps its own list and its own key. Keep the app open until the send finishes. Downloads go to Files.

## Add a computer

Add a computer and choose Pair. Parcel creates the folder. The password is used once and is not saved. Later sends use the login key.

Removing a computer can also remove that login key. The folder and the files on the computer stay. The key on this Mac or iPhone stays.

One transfer runs at a time. Stop ends it. A stopped download does not leave a partial file.

Appearance follows the Mac or iPhone, or you can choose Light or Dark in Settings.

## Build

The Mac app needs macOS 14 or later. The iPhone app needs iOS 17 or later. Open `Parcel.xcodeproj` in Xcode 16 or later, or from the `Parcel` directory:

```sh
xcodebuild -project Parcel.xcodeproj -scheme Parcel -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/Parcel.app
```

Run the tests:

```sh
swift test
```

The iPhone app is the ParcelPhone scheme. Plug in an iPhone, set the team to your Apple ID, and turn on Automatically manage signing for that target. The phone's list is separate from the Mac's, so add the computer again there.

All rights reserved. You can read this source and use the apps yourself. Selling Parcel, or a product that includes this source, needs permission from Gabe Isaac. See `LICENSE`.
