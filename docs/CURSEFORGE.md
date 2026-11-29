# Publishing on CurseForge

Releases are automated: pushing a `v*` tag runs `.github/workflows/release.yml`. That workflow runs the tests, packages the addon with the BigWigsMods packager and uploads it to CurseForge, and also creates a GitHub release. This works the same from a private repository.

## One-time setup

1. **Create the CurseForge project**
   1. Sign in at <https://authors.curseforge.com> (create an account if needed).
   2. Click **Create Project**, choose game **World of Warcraft**, class **Addons**.
   3. Fill in:
      - **Name:** Completionist Q (CurseForge derives the slug from it).
      - **Summary:** "Plans one short route through all your quest turn-ins and guides you stop by stop."
      - **Category:** Quests & Leveling (optionally also Map & Minimap).
      - **License:** GNU General Public License version 3 (GPLv3), to match `LICENSE`.
      - **Description:** paste the top of `README.md`. Upload screenshots via the project's **Images** tab, because images in a private GitHub repository are not publicly reachable.
   4. Submit. New projects are reviewed by CurseForge before they go public, which can take from a few hours to a few days.
2. **Note the project ID.** It is shown as **Project ID** in the "About Project" box on the project page.
3. **Put the ID in the TOC.** In `CompletionistQ.toc`, add this under `## X-License`:
   ```
   ## X-Curse-Project-ID: 123456
   ```
   using your number. Commit this change.
4. **Create a CurseForge API token**
   1. Go to <https://authors.curseforge.com/account/api-tokens>.
   2. Click **Generate Token** and name it e.g. `github-completionist-q`. Copy it: it is only shown once.
5. **Store the token as a GitHub secret**
   1. Open GitHub → the repository → **Settings → Secrets and variables → Actions → New repository secret**.
   2. Name: `CF_API_TOKEN`. Value: the token.
   3. Do not commit the token anywhere.
6. **Check that Actions is enabled.** Under **Settings → Actions → General**, select "Allow all actions" (or at least allow `actions/*`, `leafo/gh-actions-lua` and `BigWigsMods/packager`). Under **Workflow permissions**, select "Read and write permissions" so the workflow can create the GitHub release. Private repositories use GitHub Actions minutes from your plan; one release takes about a minute.

## Optional: show the related addons on the project page

Completionist Q works with Shortest Path Forever, TomTom and QuestieDB, none of them required (`## OptionalDeps` in the TOC). To list them under "Relations" on CurseForge, add them as optional dependencies when uploading (the upload form has a Relations section), or in `.pkgmeta`:

```yaml
optional-dependencies:
  - shortest-path-forever
  - tomtom
  - questiedb
```

Check each slug against the project's CurseForge URL first: a slug CurseForge does not know can make the upload fail, so add this only after a first release has worked.

## Every release

1. Make sure `main` is green: the CI workflow passed.
2. Add a changelog entry (optional). Without a `CHANGELOG.md`, the packager writes a changelog from the commit messages since the last tag.
3. Tag and push:
   ```
   git checkout main && git pull
   git tag -a v0.1.0 -m "v0.1.0"
   git push origin v0.1.0
   ```
4. Watch **Actions → Release**. The packager log should show:
   - "Uploading to CurseForge";
   - the game version it picked from `## Interface: 16001`, uploaded under CurseForge's WoW Forever version type.
5. The file appears under the project's **Files** tab. Tags work like this:
   - `v1.2.3` is a release.
   - `v1.2.3-beta1` is a beta and `v1.2.3-alpha1` an alpha. Only users who opted in to betas or alphas get those.

## When the upload fails

- **"invalid game version" / no matching version.** CurseForge has not listed the client version that matches the TOC interface number yet. Either wait for CurseForge to add it, or upload the zip by hand once (see below) and pick the WoW Forever version in the form.
- **401 / 403 from CurseForge.** The token is wrong, expired, or the `CF_API_TOKEN` secret name has a typo.
- **No upload happened at all.** Check that the TOC line is exactly `## X-Curse-Project-ID: <number>`, and that the pushed tag starts with `v`.

## Manual upload (fallback)

1. Get the zip: from the GitHub release, or from the *Package (no upload)* workflow's artifact (Actions tab). Those carry the version number. (`git archive --prefix=CompletionistQ/ --format=zip -o CompletionistQ.zip HEAD` also works and needs nothing installed, but the version then reads `dev`.) The zip must contain `CompletionistQ/CompletionistQ.toc`.
2. On the project page, open **Files → Upload File**.
3. Choose the zip, release type, and the **WoW Forever** game version. Add a changelog and submit.

## Test before publishing

Install it locally first, without CurseForge: see [Install and test without CurseForge](../README.md#install-and-test-without-curseforge), then work through [TESTING.md](TESTING.md). Replace the preview renders in `docs/screenshots/` with real in-game screenshots before using them on CurseForge.
