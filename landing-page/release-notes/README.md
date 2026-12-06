# Release notes waiting to be published

One file per version, `<version>.html`: the entry that `scripts/release/publish-site.sh` inserts at the top of
`releases.html` when it publishes that version, then deletes. Nothing in this folder is deployed (`build.sh`
copies only the pages it names), so an entry can be written before the release without the website announcing
it. `{{RELEASE_DATE}}` becomes the publication date. The entry must carry `data-version="<version>"`.
