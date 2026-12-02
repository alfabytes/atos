## Summary

<!-- Describe what this PR changes and why. -->

## Type of Change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation / chore
- [ ] Refactor / tests

## Verification

- [ ] `swift test --disable-xctest --enable-swift-testing` passes
- [ ] `./scripts/bundle.sh` succeeds (`./scripts/dmg.sh` if packaging changes)
- [ ] `codesign --verify --deep --strict build/ATOS.app` passes
- [ ] Tested manually in `ATOS.app` (include screenshots for UI changes)
