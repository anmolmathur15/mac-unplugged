# Local comparison API

Requires Node.js 24. Start with:

```sh
node reporting/server.ts
```

The service listens only on `127.0.0.1:8787`. It opens the history database read-only from `$HOME/Library/Application Support/mac-unplugged/history.sqlite`. It can also read existing Battery Session history at its original path. Set `MAC_UNPLUGGED_DB` to use another database. It requires `PRAGMA user_version = 1`.

Compare two session UUIDs:

```sh
curl 'http://127.0.0.1:8787/v1/compare?left=<uuid>&right=<uuid>'
```

Requests with an unexpected `Host` or any `Origin` header are rejected. The service does not enable CORS. Run the fixture tests with `node --test reporting/test.mjs`. Set `BATTERY_HTTP_TEST=1` to also start the server and verify the HTTP contract on loopback.
