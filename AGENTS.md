# Release policy

Unless Pete says otherwise, prepare one version bump per PR, including docs and maintenance PRs. Base it on the latest `origin/main` version. Update the same bump when a PR changes rather than bumping again for each commit.

- Patch by default for fixes, documentation and maintenance.
- Minor for backward-compatible new features or public API additions. Reset the patch to zero.
- Major for breaking changes, or when a significant change warrants one. Ask Pete before making a major bump unless he explicitly requested it. This applies even before 1.0. Reset the minor and patch to zero.

Update `spec.version` in `rack-request-guard.gemspec`, the installation example in `README.md` and the release notes in `CHANGELOG.md` together. After both Rack jobs pass on `main`, CI tags the commit and publishes to RubyGems. Leave tagging and publishing to CI.
