# Streaming and video

The tools behind a stream to Twitch, Kick and YouTube, and behind the videos cut
from its recordings. This page says where each tool comes from. It also holds
the setup steps that live in a browser, where Nix has nothing to declare.

Stream keys, account logins and private chat links stay out of this repo, the
Nix store, logs and terminal output. That rule covers every section below.

## Who owns what

| tool | job | owner |
| --- | --- | --- |
| OBS Studio | stream and record | Nix, [home/obs.nix](../home/obs.nix) |
| ffmpeg, yt-dlp, whisper.cpp | convert, fetch, caption | Nix, [home/video-tools.nix](../home/video-tools.nix) |
| LosslessCut | cut with no re-encode | Flatpak, `./bootstrap.sh flatpaks` |
| FilmCraft | edit and export | the ArtCraft Launcher, outside this repo |
| Totem | play a recording | the distro desktop |
| Discord | voice | vendor `.deb`, outside this repo |
| Social Stream Ninja | one window for three chats | Chrome, steps below |

OBS, ffmpeg and whisper start through the pinned `nixGLNvidia`. Each module's
header comment records the failure that made that necessary. The pin must match
the host driver, see the last section.

FilmCraft and the rest of the ArtCraft suite are not reproduced by a rebuild.
The launcher downloads each app's `.deb` into `~/.cache/artcraft-launcher` and
installs it with `apt-get`. It updates the apps and itself the same way, read
off `/var/log/apt/history.log` on 2026-12-24. The launcher's README says it uses
the `.rpm` through dnf or zypper where those are the package managers.

The repo leaves the launcher alone on purpose. The owner decided this on
2026-12-24. The developer ships a new launcher build almost daily, by the
owner's account. `dpkg.log` agrees in kind, with ArtCraft installs or upgrades
on 20 separate days between 2026-10-15 and 2026-12-07. The launcher installs its
own updates, so the copy on disk follows the developer. A version or hash pinned
here would be stale within a day. A Nix package would freeze the launcher at
whatever version the module named, since the store is read-only. So no module
and no `bootstrap.sh` function installs it, and none should be added.

On a fresh machine, install the launcher by hand from its project page at
<https://github.com/storytold/craft-launcher>. Then install the apps from inside
it. That flow is unverified, since no fresh machine was available.

## Merged chat with Social Stream Ninja

Social Stream Ninja reads Twitch, Kick and YouTube chat into one page, which it
calls the dock. It is not in nixpkgs and not on Flathub, checked 2026-12-24. The
browser extension is the form used here. Reading chat reuses the logins Chrome
already holds, so reading adds no stored token.

These steps come from the project's own guide, read 2026-12-24. They are
untested on this machine.

1. Install the extension from the
   [Chrome Web Store](https://chromewebstore.google.com/detail/social-stream-ninja/cppibjhfemifednoimlblfcmjgfhfjeg).
2. Open each chat as a pop-out window. On Twitch, click the gear icon and select
   "Pop out chat". On YouTube, click "Pop out chat" in the top-right corner of
   the live chat. The project lists Kick as a pop-out source too.
3. Click the extension icon. Click the on/off button until the icon turns green.
4. Open the "Main chat overlay & control dock" link from the extension popup.
   That page is the one window.
5. Keep the three pop-out windows open and not minimized. The project's download
   page warns that many browsers throttle minimized and background tabs.

Replying is partly confirmed. The guide says this:

```
Social Stream Ninja supports two-way chat functionality for most platforms.
```

Sending is where a new token appears. The Kick page says sending needs its own
"Sign in with Kick" in WebSocket mode. That is an OAuth grant of its own, apart
from the Chrome login. No page read names Twitch or YouTube sending outright. A
test message from the dock settles it.

### The dock link is private

The dock link carries the session ID. The project's README says this:

```
Treat your session ID and password as private.
```

Do not paste the link into this repo, a commit message, a screenshot or a log.
OBS can load a URL as a custom browser dock. If the dock link goes there, OBS
keeps it under `~/.config/obs-studio`, which is already outside the repo.

### Lite, with no extension

Social Stream Ninja Lite runs in a browser tab or an OBS custom dock and needs
no install. Its page says to sign in to YouTube or Twitch under Sources. For
Kick it says to choose Connect and enter the channel. To run it inside OBS, the
page says to open Docks, then Custom Browser Docks, and paste the dock URL.

The trade is where the sign-in happens. OBS runs its embedded browser with
`no_sandbox = true`, read in `obs-browser-plugin.cpp` at OBS 33.0.3. A Chrome
tab keeps the sign-in inside Chrome's sandbox. Whether Lite can reply is
unverified.

### What Twitch allows

Twitch's Terms of Service, last modified 08/12/2026, set this condition on a
simulcast:

```
You do not use third-party services that combine activity from other platforms
or services on your Twitch stream during your Simulcast, such as merging chat or
other features, to ensure the Twitch community is included in the entirety of
the experience of your livestream.
```

Its Simulcasting Guidelines FAQ answers the personal case:

```
Can I use third-party tools that combine activity from other platforms or
services such as chat if I am just using them for my personal usage?

Yes, you are free to use tools that are for your personal use.
```

Reading the dock on a second monitor is personal use. A merged chat overlay in
a scene sent to Twitch puts other platforms' activity on the Twitch stream.
Keep the "Featured chat overlay" link out of any scene that goes to Twitch.
That reading of "on your Twitch stream" is an inference, drawn from the two
passages above.

### What was ruled out

Streamlabs Desktop ships for Windows and macOS only. AxelChat reads all three
chats and cannot send, with its request for sending still open as issue 488.
Chatterino7 covers Twitch and Kick and has no YouTube support. Restream Chat
reads and replies only while the stream goes out through Restream. Casterlabs
Caffeinated offered a Windows installer only on 2026-12-24. Its repository
showed Linux work in progress that week.

Social Stream Ninja also ships a desktop AppImage. Release v0.4.73 was 617 MB.
It holds its own logins, apart from Chrome's. It is the next thing to try if
the pop-out windows prove awkward.

## Captions with whisper.cpp

FilmCraft 0.21.1 has caption tracks and imports SRT files. Its own speech to
text is absent from the installed build. On 2026-12-24 the command printed:

```
speech-to-text is not available in this build (built without the `whisper` feature); import a transcript with transcript.set instead
```

So whisper.cpp writes the SRT and FilmCraft imports it. Fetch a model once. The
model is 141 MiB for `base.en` and lives outside the store.

```
mkdir -p ~/.local/share/whisper
whisper-cpp-download-ggml-model base.en ~/.local/share/whisper
```

If the download is cut short, delete the partial file before running it again.
The helper skips any file that already exists, whole or not.

Find the track that holds the voice. That is an OBS audio setting, so this repo
cannot know it. This lists the audio streams in file order, with a title where
the file has one:

```
ffprobe -v error -select_streams a -show_entries stream=index:stream_tags=title -of csv=p=0 recording.mkv
```

Audio streams count from zero in `-map`. The first is `0:a:0` and the third is
`0:a:2`. Put the right number in place of `N` below.

```
ffmpeg -i recording.mkv -map 0:a:N -ar 16000 -ac 1 mic.wav
whisper-cli -m ~/.local/share/whisper/ggml-base.en.bin -f mic.wav -osrt -of mic
```

That writes `mic.srt`. In FilmCraft, use Import Captions and pick the file.
The whole path ran on 2026-12-24, through `filmcraft-cli`, and gave one caption
on track C1.

A wrong track fails in silence. In the same test, a track with no speech gave
exit 0 and an empty SRT. Pointing `whisper-cli` at the MKV itself did the same,
because the speech sat on the third track. Check that `mic.srt` is not empty.

Check the log line when speed matters. On the GPU `whisper-cli` prints
`using Vulkan0 backend`. On the CPU it prints `no GPU found` and still exits 0.

## LosslessCut and its sandbox

The Flatpak's fixed grants are `~/Downloads`, `~/Public` and `~/Videos`. How it
treats a file picked from elsewhere is unverified. Keep recordings under
`~/Videos`, or grant the recording directory once:

```
flatpak override --user --filesystem=/path/to/recordings no.mifi.losslesscut
```

## After an NVIDIA driver upgrade

Three things follow the host driver, and each fails in its own way when stale.

1. Bump the nixGL pin in `flake.nix` with `scripts/nixgl-nvidia-refresh.sh`. The
   comment beside the pin holds the procedure.
2. Run `home-manager switch`. Editing the pin changes nothing until the profile
   is rebuilt.
3. Run `flatpak update`. The comment in `flatpaks()` in `bootstrap.sh` explains
   why.

A stale pin was tested on 2026-12-24 with an older launcher still in the store.
`whisper-cli` printed `no GPU found`, ran on the CPU and exited 0. OBS's helper
reported `nvenc_supported=false`, which leaves OBS without NVENC. `ffmpeg`
failed loudly with `CUDA_ERROR_SYSTEM_DRIVER_MISMATCH`.
