# Vendored: mediaremote-adapter

- Upstream: https://github.com/ungive/mediaremote-adapter
- Version: v0.9.1 (commit ca788dc4375c50433e64c7891a8002eda2018a3d)
- License: BSD-3-Clause (see LICENSE)

Copied unmodified, minus the test client (except the `src/test/NowPlayingTest.h` header the adapter includes), docs and build files. Inlet's
`scripts/build-app.sh` compiles it into `MediaRemoteAdapter.framework` and
bundles it with `bin/mediaremote-adapter.pl`.

To update: copy `bin/`, `include/`, `src/{adapter,private,utility}`, `src/test/NowPlayingTest.h` and
`LICENSE` from a new release, update this file, and test on the latest macOS.
