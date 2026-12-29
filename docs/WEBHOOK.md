# Webhook: tell another service that a workout was uploaded

Since 0.7.0 NextSet can call a web address of your choice after it has uploaded a workout to
Liftosaur. The call only says "sync now"; the receiver reads the workout from Liftosaur itself.
It is off until you enter an address.

## Set up

In the Garmin Connect or Connect IQ app on your phone, open NextSet's settings:

1. **Webhook URL (https)**: the address to call. Only `https://` works, up to 512 characters.
   The field is masked because such an address usually contains a secret.
2. **Save Garmin activity**: leave it on, unless the receiver creates the Garmin activity (see
   below).

On the watch, **Settings → Test webhook** sends one call and shows the result. The item appears
only when a valid address is set.

## What is sent

One `POST` with an empty body and `Content-Type: application/json`. No workout data, no Liftosaur
key, no device id. Anything secret is only in the address you entered yourself, so treat the
address like a password.

- NextSet calls the address after the upload to Liftosaur is done, once for all workouts uploaded
  in a row (it queues at most four).
- Any answer with a 2xx status counts as delivered. The answer's content is ignored, but it should
  be JSON or plain text: Garmin's software can turn an HTML page into "HTTP 404".
- Without an answer (no phone connection, timeouts, server errors) NextSet tries again while it is
  open and at every launch, for up to seven days.
- Any other answer (for example 401, 404, 412) is final for this call. The reason is in **Settings
  → Diagnostics** ("Webhook: HTTP 412"). The next uploaded workout calls again.
- If you close NextSet before the call went out, it is sent at the next launch.

The watch shows only the host name of the address, never the rest.

## With liftosaur2garmin (Instant Sync)

[liftosaur2garmin](https://github.com/Zettt/liftosaur2garmin) is an independent project. Its Instant
Sync address makes it read your latest Liftosaur workouts and create the Garmin activity.

- Enter the Instant Sync address with `https://`. Its dashboard may show it with `http://`, which
  does not work on a watch.
- Without a limit it syncs only your latest workout. With `&limit=4` at the end of the address it
  syncs the last four, so that workouts NextSet uploaded together are all picked up.
- **Do not add `&limit=4` at first.** liftosaur2garmin shows workouts that NextSet has already saved
  to Garmin Connect as "Not on Garmin", so it could upload up to three older ones a second time. Add
  it only when liftosaur2garmin shows your last four workouts as synced.
- Today this address contains your **Liftosaur API key**, which gives full access to your Liftosaur
  account. Enter it only for a server you trust.
- Turn **Save Garmin activity** off, otherwise you get two activities for each workout.

### What you lose with "Save Garmin activity" off

NextSet then records nothing itself:

- Heart rate comes from the watch's all-day monitoring, not from a recorded activity.
- Garmin's training effect, training load and recovery time may be missing.
- If the webhook fails, the workout does not reach Garmin Connect. Home then shows "Garmin sync
  failed" with the code, also after a restart, until a call gets through (**Test webhook** counts).
  The workout itself is safe in Liftosaur and in NextSet's history.

The setting is read when a workout starts. A running workout is never changed.

## Your own receiver

Anything that accepts a `POST` over HTTPS works, for example a Home Assistant webhook or a small
script. It must not expect a body. Answer quickly with a 2xx status and JSON or plain text; do slow
work afterwards.
