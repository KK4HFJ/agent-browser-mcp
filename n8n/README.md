# n8n: agent browser lanes + lock

## 1. Create the lock table

In n8n, go to **Overview → Data tables → Create**, name it `browser_lock`, and add these columns:

| Column | Type |
|---|---|
| `lane` | Number |
| `owner` | String |
| `expires` | Number |
| `note` | String (optional, for your own labels) |

Add one row per lane: `lane = 1`, `owner` empty, `expires = 0`, and the same for `lane = 2`.

## 2. Import the workflow

1. **Workflows → Import from File**, and pick `agent-browser-lanes-lock.json`.
2. Open **Read lane lock** and **Claim or release lane**, and pick your `browser_lock` table in each. The file carries the placeholder `REPLACE_WITH_browser_lock_TABLE_ID`.
3. Save. **Don't publish it.** Run it from n8n's MCP server (enable "Available in MCP" in the workflow settings) or manually.

## 3. Use it

```json
{ "lane": 2, "owner": "my-agent", "tool": "browser_navigate", "args": { "url": "https://example.com" } }
{ "lane": 2, "owner": "my-agent", "tool": "browser_snapshot", "args": {} }
{ "lane": 2, "owner": "my-agent", "tool": "__release" }
```

- `owner` is required. Use a different one per agent or job.
- Each call renews the lease for 10 minutes. Another owner gets an error until the lease expires or is released.
- The lane-to-endpoint map is in the **Check lock** code node: lane 1 → `http://agent-chrome:8931/mcp`, lane 2 → `http://agent-chrome-2:8931/mcp`. Edit it if you rename containers or add lanes, and widen the `[1, 2]` check to match.
