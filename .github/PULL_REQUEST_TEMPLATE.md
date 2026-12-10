## What and why

<!-- What does this change, and why? Link the issue: Closes #123 -->

## How it was tested

<!-- Macs, displays, macOS versions, devices. Mention anything you could not check. -->

## Screenshots

<!-- For UI changes: light, dark and matte. -->

## Checklist

- [ ] `make test` passes
- [ ] `python3 scripts/test_nova_agent_hook.py` passes
- [ ] `make build` succeeds (project regenerated with `make project`, `Nova.xcodeproj` not edited by hand)
- [ ] New user-facing strings are in `Resources/Localizable.xcstrings` in English and Turkish
- [ ] UI changes include screenshots in light, dark and matte
- [ ] Only official, documented Apple APIs are used
- [ ] Secrets stay in the Keychain and nothing sensitive is logged
- [ ] Accessibility labels are kept or added
