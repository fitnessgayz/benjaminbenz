# GRUNTR Studio program transfer

Studio can send a coached client an assigned program from its server. The program appears under **Trainer Program** in GRUNTR. The transfer changes the program title, summary, and workouts. GRUNTR retains the previous program in the transfer history.

## Enable a client

1. In **GRUNTR Admin → Studio**, the verified GRUNTR owner selects an existing coached client and identifies the Studio trainer.
2. The owner copies the key when it appears and transfers it to the Studio integration operator through a secure channel. The key is shown once.
3. Studio stores the key on its server, tied to the approved trainer and client. Send it in the `Authorization` header. The key itself identifies the destination client.

The owner can revoke the link in GRUNTR Admin. The client needs an active Personal Training or Online Training account.

## Send a program

Use `https://qukdfjeupjhpthfbaonv.supabase.co/functions/v1/studio-program-transfer` for both requests.

1. Call `GET` with `Authorization: Bearer <studio-key>`. GRUNTR responds with `{"revision":"…"}` and a quoted `ETag` header.
2. When the trainer confirms **Send to GRUNTR**, call `POST` with the same bearer, `Content-Type: application/json`, `If-Match` set to the GET response's ETag, and an `Idempotency-Key` unique to this send. Keep that key and request together for retries.

Example request body

```json
{
  "title": "Strength block",
  "summary": "Two days per week.",
  "workouts": [
    {
      "title": "Lower body",
      "focus": "Strength",
      "exercises": [
        {
          "name": "Goblet squat",
          "sets": 3,
          "reps": {"min": 8, "max": 12},
          "rest_seconds": 90
        }
      ]
    },
    {
      "title": "Upper body",
      "format": "superset",
      "groups": [
        [
          {"name": "Dumbbell bench press", "sets": 3, "reps": 8},
          {"name": "Seated cable row", "sets": 3, "reps": 10}
        ]
      ]
    }
  ]
}
```

Straight sets are the default and use `exercises`. Workouts with `format` set to `superset` or `circuit` use `groups`, an ordered array of exercise lists. A superset group supports up to two exercises and a circuit group supports up to eight. A single exercise in a group is an independent exercise. Programs support one to seven workouts and up to 26 exercises per workout. Each exercise needs a name, 1–20 sets, and a rep count or range from 1–200. `rest_seconds` and an array of short `instructions` are optional.

## Responses

| Status | Meaning |
| --- | --- |
| `201` | Program assigned. The response includes `assignment_id`, `revision`, and `replayed: false`. |
| `200` on retry | The same send was already accepted. The response returns its original assignment ID with `replayed: true`. |
| `400` | Invalid program or request headers. The JSON response identifies the field when possible. |
| `401` | Studio key is missing, invalid, or revoked. |
| `409` | The linked client is unavailable or the idempotency key was reused with different data. Use the response's `error` to distinguish these cases. |
| `412` | The program changed since the GET request. Fetch the latest revision and let the trainer confirm before sending again. |
| `413` | Request exceeded the 128 KiB limit. |
| `415` | Request needs the `application/json` content type. |
| `428` | The `If-Match` header is required. |
| `503` | Temporary service failure. Retry the same request with the same idempotency key. |
