# Letterpush

An iOS editor for blogs built with static site generators (Hugo first).
Write posts in Markdown, add photos, and commit and push them to the blog's git repository.

Status: spike. The current app only checks that the git layer works on a real device
(filtered fetch over smart HTTP, commit with libgit2, push).

## How the git layer works

- All network traffic is our own smart HTTP client on `URLSession` (Swift).
  - Fetch uses protocol v2 with `filter blob:limit=100k`, so large images are not downloaded.
  - Push sends a pack built by libgit2 to `git-receive-pack`.
- libgit2 is used only for local work (object database, pack indexing, trees, commits, pack building).
  It is built without network support (`scripts/build-libgit2.sh`) and linked statically.

## Building

There is no local Mac build. GitHub Actions builds the app (`.github/workflows/build.yml`)
and uploads it to TestFlight (`.github/workflows/testflight.yml`, manual).
