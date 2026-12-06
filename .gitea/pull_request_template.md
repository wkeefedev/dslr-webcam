## What and why

## Checks
- [ ] `xcodegen && xcodebuild -scheme DSLRCam test` passes on a clean clone
- [ ] `xcrun swift-format lint -r App Extension Tests` is clean
- [ ] New logic has a test (or the PR says why not)

## Security
- [ ] No new entitlements, or each one is justified here
- [ ] Frames/IPC from the camera or another process are validated before use
- [ ] No new dependencies, or licence and source noted in THIRD_PARTY_NOTICES
- [ ] No secrets, team IDs or signing material committed
