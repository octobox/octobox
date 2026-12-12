# Octobox API

Copy your API token from [settings](/settings) and send it in the `Authorization` header over HTTPS. The token grants write access, including permission to delete your account.

Set `OCTOBOX_URL` to your instance URL without a trailing slash and `OCTOBOX_TOKEN` to your token. This request lists unread review requests in your inbox.

```sh
curl --get "$OCTOBOX_URL/api/notifications.json" \
  --header "Authorization: Bearer $OCTOBOX_TOKEN" \
  --data-urlencode 'q=inbox:true unread:true reason:review_requested'
```

## OAuth clients

An instance operator registers each client and its exact callback URL. For example, run this in a Rails console with the callback URL for your extension.

```ruby
client = Doorkeeper::Application.create!(name: 'Octobox extension', redirect_uri: 'https://client.example/callback', confidential: false, scopes: 'read write')
puts "Client ID: #{client.uid}"
```

Use `/.well-known/oauth-authorization-server` for discovery. Request an authorization code at `/oauth/authorize` with a fresh `state` and an `S256` PKCE challenge. Check the returned state and exchange the code within five minutes at `/oauth/token` with the original verifier. Send the access token in the same bearer header as a personal token.

Access tokens expire after one hour. Each refresh replaces both tokens, so save the new pair before making another request. Users can revoke access under **Settings > Manage connected applications**.

The default `read` scope covers notifications, comments, pinned searches and the profile. Request `write` for starring, archiving, muting or marking notifications read. Posting replies requires `comment`, and starting a sync requires `sync`. OAuth clients cannot delete notifications, change pinned searches or manage the account.

## Search and pagination

Without filters, the list shows your inbox. A search with `q` includes archived notifications unless you add `inbox:true`. Add title words to search subject titles, as in `repo:octobox/octobox -author:dependabot pagination`.

| Filter | Example |
| --- | --- |
| Repository or owner | `repo:octobox/octobox`, `owner:octobox` (also `org:` or `user:`) |
| Subject | `type:issue,pull_request number:42` |
| People | `author:andrew assignee:andrew` |
| Labels | `label:"help wanted"`, `unlabelled:true` |
| Reason, state and checks | `reason:mention,assign state:open status:success` |
| Inbox and read state | `inbox:true`, `archived:true`, `unread:false`, `starred:true`, `muted:false` |
| Subject and repository flags | `draft:false`, `bot:false`, `locked:true`, `private:true` |
| Sorting | `sort:updated order:desc`, `sort:read order:asc`, `sort:subject order:asc` |

Separate alternative values with commas and quote values that contain spaces. Prefix a filter with `-` to exclude matches, except for `unlabelled`, `sort` and `order`. The separate query parameters `starred=false` and `archive=false` leave those views off. To exclude starred notifications, use `q=inbox:true starred:false`.

Pages start at 1 and default to 20 records. Set `per_page` up to 100 and follow `pagination.total_pages`. Counts by type and reason cover all matching pages. The `unread_repositories` counts include only unread matches.

For incremental reads, send `since` as an RFC 3339 timestamp with a time zone, such as `2026-01-01T12:00:00Z`. Results include only notifications whose `updated_at` is later than that instant. Local actions such as starring and archiving leave that timestamp unchanged. Keep the same cutoff through all pages. A sync stores notifications one at a time, newest first, so a read made during a sync can return a newer notification before an older one is stored. Call `GET /api/notifications/syncing.json` before and after a read, and when both calls return `200`, set the next cutoff to the newest `updated_at` you received. If either call returns `423`, a sync is running; reuse the previous cutoff for the next read. A reused cutoff returns notifications you already received, so deduplicate on the `id` and `updated_at` pair. A background sync started by a GitHub webhook runs while that endpoint returns `200`, and a read that overlaps one can finish before the sync stores an older notification, whose `updated_at` is then earlier than your next cutoff. Read without `since` periodically to collect any notification stored with an `updated_at` earlier than your cutoff.

## Notifications and comments

Use the Octobox `id` from the list for `GET /api/notifications/{id}.json`. Reading a notification leaves its unread state unchanged. To fetch stored comments and reviews in chronological order, use `GET /api/notifications/{id}/comments.json` with the same pagination parameters. A comment page beyond the last returns `404`.

To reply, send `POST /api/notifications/{id}/comments.json` with `Content-Type: application/json` and a body like `{"comment":{"body":"I can review this today."}}`. Thread display must be enabled and your account must have permission to comment. A `202` returns the stored comment. Its `github_id` is `null` until GitHub confirms delivery, so look up that `id` in the thread before retrying.

For bulk actions, repeat `id[]` for each notification, as in `id[]=42&id[]=43`. With `id[]=all`, the action applies to every match across pages. Use the same `q` and `since` as the list request to limit the selection. Include `inbox:true` in `q` to limit it to the inbox; other queries also match archived notifications. Explicit IDs take precedence over filters.

See the [OpenAPI document](https://github.com/octobox/octobox/blob/main/openapi.yaml) for paths, request bodies and response fields. Read the `error` field on failed requests and `errors` for existing validation responses with status `422`.
