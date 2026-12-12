# Photos and files on an issue

On a phone, every issue page has **Photos and files** under the description, if you're allowed to add files to the issue. On a computer, use Redmine's own file field when you edit the issue.

## Adding them

1. Tap **Take photo** to open the camera, or **Add files** to pick photos or files already on the phone. Do it again to add more.
2. Tap **Remove** on any you don't want.
3. Write a **Note** if you like. It goes in the issue's history with the files.
4. Tap **Add to #…** (the issue's number).

Everything is added in one history entry. The progress shows while it uploads.

> [!IMPORTANT]
> Keep the page open until it's done.

## Photos are made smaller

Photos are shrunk on the phone before they upload, to at most {{qbo_value(pwa.photo_size)}} pixels on the longest side, at {{qbo_value(pwa.photo_quality)}}% JPEG quality. They upload much faster and are still sharp enough to read a part number. Shrinking also removes the photo's location.

Other files upload as they are. A file bigger than Redmine's attachment limit is refused before it uploads, with the limit shown.

## If it fails

The message says why. Check your signal and tap **Add to #…** again. If it says some files were not uploaded, add those files again.
