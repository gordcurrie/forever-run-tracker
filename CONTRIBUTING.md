# Contributing

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Issues

- **Bugs.** Use the bug report template. Include your client build (`/dump GetBuildInfo()` in game), the addon version, what you did, and any Lua error text.
- **Ideas.** Open an issue before writing a big change, so we can agree on the approach first.

## Pull requests

- Keep each PR to one concern, branched off `main`. Small is easier to review.
- Add or update a spec in `spec/` for any behaviour change. The specs run the addon against the stub client in `spec/wow.lua`; extend the stub if you use API it doesn't have yet.
- Run `make test lint` before pushing. CI runs the same checks on every PR.
- Test in game on WoW: Forever if you can (`make addon`, then `/reload`), and say in the PR what you checked.
- Use `Closes #N` in the PR body when it fixes an issue.

See the Develop section of the [README](README.md) for tools and make targets, and [DESIGN.md](DESIGN.md) for how the addon works and what's known about the Forever client.
