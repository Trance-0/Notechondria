# Local data archives (`.nchron` v1)

Use a `.nchron` archive to move local content between devices or restore a managed folder. The archive is an **unencrypted ZIP**. It can contain private text, profile information, media and saved note versions. Store it somewhere private. A [course Markdown ZIP](integrations/course-repo-format.md) and a [GitHub account backup](integrations/github-sync.md) have different layouts.

## Choose the destination

| Source | Restore to device | Restore to an empty folder |
| --- | --- | --- |
| Device | Replace local drafts, courses, settings, cache, stats and logs. Apps also read the optional data they support. | Create Markdown notes, metadata files, courses and attachments. Rebuild course links and remap local media references. |
| Managed folder | Use the portable copy of active notes as private drafts, with courses and queued attachments. | Use the managed snapshot, including saved versions, trash and supported assets. Assign a new folder identity. |

1. In Editor or Portal, open **Settings → Local data**. In Library, the archive controls are in **Settings**. Choose **Export device archive**. For a connected folder, choose **Settings → Local folder → Save archive**. Check the source, destination, size and counts of notes, courses and attachments in the preview before saving.
2. For device recovery, choose **Restore device archive**. Check the source app, filename, size and counts in the preview. The confirmation is delayed five seconds because this replaces current local data. Make a separate backup first. Your current sign-in and server address stay in place.
3. For folder recovery, select an **empty** folder from the local folder connection screen and choose **Start from an archive**. Review the converted contents and choose **Restore into folder**. Existing libraries cannot be merged this way. If interrupted, select the same folder and original archive again. A changed file stops recovery before it can be overwritten.

A device restore checks the recorded owner against the active or retained session. A foreign-data owner takes precedence over the local-data owner, followed by the exporting profile's username for older archives. If the account differs, sign out or switch to the matching account. If a session has no identifiable profile, sign in again or sign out. Restoring while signed out preserves the recorded owner.

**History and bookmarks.** Each app keeps reading history and local bookmarks separately on the device, scoped to the account, guest or folder. They stay outside `.nchron`. The **History** tab holds up to 100 recently opened notes and supports pausing or clearing the list. Signed-in bookmarks for cloud notes sync through the [bookmarks API](api/backend_api_spec.md#notes-versions-and-bookmarks). Folder note versions are part of the managed snapshot.

## Required layout

```text
VERSION                    # ASCII 1, the package format version
manifest.json              # export metadata
settings.json              # profile settings object
local_settings.json        # device preferences object
stats.json                 # local statistics object
cache.json                 # local cache object
courses.json               # array of course objects
drafts.json                # array of draft objects
logs.json                  # array of redacted log strings
```

The optional files `planner_events.json` and `calendar_feeds.json` hold arrays. `activity_week.json` and `front_page.json` hold objects. Missing optional files default to empty arrays or objects. Older archives can carry planner data from previous versions. The writer keeps only limited calendar feed metadata and excludes subscription URLs and feed cache copies.

### Example manifest

```json
{
  "app": "editor",
  "exported_at": "2026-04-18T15:42:00Z",
  "app_version": "0.1.38",
  "package_version": "1",
  "counts": {
    "drafts": 12,
    "courses": 3,
    "logs": 80,
    "planner_events": 0,
    "calendar_feeds": 0,
    "queued_attachments": 2
  },
  "profile": {"username": "alice"}
}
```

`app` identifies the exporting app. Editor uses `editor`, Library retains `planner` and Portal uses `portal`. `app_version` is diagnostic. The root `VERSION` controls compatibility. The reader computes counts from decoded data for the preview. Missing, invalid or unsupported versions, missing required files, malformed buckets, duplicate ZIP paths or failed checksums prevent restore.

### Queued attachments

Each draft can have a `queued_attachments` list in its `metadata_json` string. Export writes the bytes to `attachments/<draft-client-id>/<filename>` and replaces `bytes_base64` with a `path` to that entry. Storage names are sanitized and collisions receive numeric suffixes such as `-2`. Import also accepts legacy inline bytes. A queued attachment needs a single valid source, 1 byte to 50 MiB, and a matching `size_bytes` when present. Missing, ambiguous or invalid attachments stop the restore.

### Managed folder snapshot

Folder exports add `folder/` alongside the portable data. A snapshot includes the folder manifest, note bodies and sidecars, courses, profile, history, recycle bin, supported assets and legacy event records where present. It excludes Git metadata, hidden files, unrelated files, calendar feed files, `.ics` subscriptions, locks and journals. A device archive has no folder snapshot.

The folder importer validates the managed paths, records progress in `.notechondria/import.json`, then writes the library manifest last. It checks the archive name and checksum before resuming. The original folder stays unchanged. See [local folder mode](development/local_folder_mode.md) for the on-disk layout.

## Privacy and older configuration files

Known credential fields are stripped from structured archive data and log text is redacted. Check user-authored content, including free text, attachments and MCP instructions, before sharing an archive.

Legacy `.env` downloads can restore only a confirmed `API_BASE_URL` while fully signed out. It must be a complete HTTP or HTTPS address without embedded credentials, query or fragment. This action leaves the local data buckets untouched.
