# FBQuickName v3 (Rootless)

A small Theos tweak that adds a draggable floating button inside the Facebook app. Tapping it opens a local name-entry panel with Vietnamese random-name generation and validation.

## Target
- Bundle: `com.facebook.Facebook`
- Package scheme: Rootless (`iphoneos-arm64`, install prefix `/var/jb`)
- UI: floating button -> name panel -> Step 1 preview

## Build
Requires Theos, an iOS SDK, clang, ldid and dpkg.

```sh
export THEOS=/path/to/theos
make clean package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1
```

The Debian package is written to `packages/`.

## Notes
- The tweak only adds its own UI; it does not submit forms or automate actions in Facebook.
- The Step 1 screen is a local preview of the entered name. Connect it to a specific Facebook flow only after verifying the relevant app UI/API.
- No clear/delete-data control is included.
