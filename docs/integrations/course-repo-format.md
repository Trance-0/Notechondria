# Course files and GitHub

A course groups notes by topic. You can start with two linked Markdown files, edit the notes in Notechondria and keep the source in your own repository. A course ZIP carries one course's text. For a device or folder backup, use a [`.nchron` archive](../export_format_v1.md). For a cloud account backup, use [GitHub Sync](github-sync.md) with a separate private repository.

## Start from the template

1. While online, sign in to the cloud app and open **Settings → Developer → Course files and GitHub**. Choose **Create from template** and enter a title, such as *Field notes*. The app creates an overview linked to a first note, in English or Chinese according to the app language. GitHub is optional at this stage.
2. Choose **Export Markdown ZIP**. Open `course-<id>.zip` and review its contents before sharing. It includes your active notes and posts, including private text, titles, source frontmatter and module folders. Attachments, comments, note history and account settings stay out of the ZIP.
3. Extract the files at the root of a dedicated private repository and commit them to its default branch. The file tree should look like this, without an extra `course-<id>` directory.

   ```text
   notechondria.course.yaml
   notes/
     basics/
       index.md
       first-note.md
   ```

4. In the [web app](https://trance-0.github.io/Notechondria/portal/), on the **GitHub App and private backups** card below the course controls, choose [Install Notechondria GitHub App](github-sync.md#connect-the-github-app) and grant access to that repository. Return to **Course files and GitHub → Show repositories**, select the repository, verify the course and branch, then **Save**. Linking records the destination. Repository writes start disabled. Each owner can link a repository to only one course. The account backup target is reserved for backups.
5. Choose **Preview import**. Check the repository, branch, section names and counts of new and updated notes. Choose **Import changes** to apply them or close the preview to leave the course untouched. If the source or mapped notes changed since preview, preview again.

The course title and description are discoverable. Starter and newly imported notes default to private. Active course subscribers can read private notes by link. Repository readers can read any files you commit, regardless of note visibility.

The [latest stable release](https://github.com/Trance-0/Notechondria/releases/latest) also includes a standalone starter, such as [`notechondria-course-template-v0.1.204.zip`](https://github.com/Trance-0/Notechondria/releases/download/v0.1.204/notechondria-course-template-v0.1.204.zip). Extract this starter into a new private repository to explore the layout before linking a course. Export your own course when you need its actual notes.

## How import matches notes

Import reads the bound repository. To try it, add `notes/basics/observations.md` with this content, commit it, then preview again.

```markdown
---
title: Observations
order: 3
tags: [fieldwork, weather]
---
Cloud cover increased at noon. See [Overview](index.md). #weather
```

The **Topics** tab groups the loaded notes using their course, module, available tags, title prefixes, hashtags and recurring title words. The example places `#weather` in the preview, so other notes using the same hashtag can appear alongside it. Inferred topics leave the source text unchanged.

The import preview should show one new note if nothing else changed. Subsequent edits to that path update the same note. The importer saves a version before replacing changed text and leaves unmatched notes in place. A renamed file can therefore create a new note while the old one remains.

For an existing course, export keeps mapped paths such as `docs/start.md`. It assigns ordinary notes names like `notes/weather/clouds-a1b2c3d4.md`, using a short part of each note's ID. Keep those filenames and the course's note titles and modules unchanged until the first import. Preview can count existing notes as updates when assigning those paths. Once linked, each path identifies its note.

An export uses `content.root: notes` unless a mapped file lives outside that directory, in which case it uses `.`. Review the included directories before linking an existing docs site. The ZIP is meant to be extracted into a repository. The local archive picker accepts `.nchron` backups.

## Configure an existing repository

Place an optional `notechondria.course.yaml` at the root. The template uses these settings.

```yaml
version: 1
preset: custom
course:
  title: Field notes
content:
  root: notes
  include: ["**/*.md", "**/*.mdx"]
```

With no config, the importer infers a preset from the file tree. List overrides such as `exclude` replace the preset list. Globs are relative to `content.root`.

| Preset | Default root | Preset exclusions |
| --- | --- | --- |
| `vitepress` | `docs` | `.vitepress/**`, `public/**` |
| `nextra` | `pages` | — |
| `docusaurus` | `docs` | — |
| `gitbook` | `.` | `node_modules/**`, `.gitbook/**` |
| `custom` | `.` | — |

- The reader fetches up to 2,000 Markdown or MDX files of at most 512 KiB each before applying the content filters. It treats MDX as source text. Your own site build controls how that text renders.
- `module_depth` defaults to 1, grouping notes by the first directory under the root. Files directly under the root use the course title. An `index.md`, `README.md` or MDX equivalent can supply the module title.
- `title_from` tries frontmatter `title`, then the first H1, then the filename. `order_keys` tries `sidebar_position`, `order` and `nav_order`. Ties favor index files and then paths. Modules sort by the lowest note order.
- Set `draft: true` or `notechondria_ignore: true` in frontmatter to skip a file during import. Set `format: post` for a short post or `format: note` for a regular note. Existing document paths remain in the repository.

## Optional writes back to GitHub

Reopen the linked repository's settings to enable **Sync course edits to this repository**. This can overwrite mapped Markdown and MDX files with their cloud versions, including saved frontmatter. Review external changes before enabling it. Only the owner's active notes with eligible paths already in the repository can be written. Site configuration, binary assets and workflows stay untouched.

The current repository's `content.root`, `include`, `exclude` and `sync.write` filters apply at write time. The default write patterns cover both `**/*.md` and `**/*.mdx`. To allow editing one module while keeping the rest read-only, add this block to the configuration. Set `write: []` to block all course writes.

```yaml
sync:
  write: ["basics/**/*.md"]
```

Both automatic writes and manual pushes require **Sync course edits to this repository**. Changing the target repository or branch disables writes unless you explicitly enable them again. The delay is 1–1,440 minutes. When the delay has elapsed, a subsequent signed-in course list request can push pending edits. To keep the repository read-only, leave sync disabled. You can still preview and import changes. **Unlink course** clears the binding and pending writes while preserving notes and repository files. Direct sync from a local folder is deferred.

## Owner API

All paths below are under `/api/v1/courses/{course_id}/`. Create the starter first with `POST /api/v1/courses/` and `{"title":"Field notes","from_template":true,"template_locale":"en"}`. The app also supports `"zh"`.

| Method and path | Effect |
| --- | --- |
| `GET export/` | Returns `{"files":{"path":"text"}}`. The client packages these files in a ZIP. |
| `GET git/` | Returns the binding, delay, pending state and last sync result. |
| `PUT git/` | Saves settings such as `{"repo":"owner/field-notes","branch":"main","sync_enabled":false,"sync_timeout_minutes":15}`. Use the selected repository's actual branch. |
| `GET git/import/` | Returns `repo, branch, modules, note_count, created, updated, warnings, sections, revision` without changing notes. |
| `POST git/import/` | Send the preview's `revision` for every import, including the first. A missing or stale revision returns 400. Success returns the counts and warnings. |
| `POST git/sync/` | Writes eligible mapped files immediately. Requires `sync_enabled: true`. Returns `repo, branch, files, commit_sha`. |
| `DELETE git/` | Unlinks the course. |
