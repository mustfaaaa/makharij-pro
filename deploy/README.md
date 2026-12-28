# Putting the backend on a server

The same files work on Oracle, Azure and AWS, on Intel/AMD and on ARM machines.

**The server:** Ubuntu 24.04, 2 CPU cores, 4 GB of memory, a public address, and ports 22, 80
and 443 open in the provider's own firewall, and 20 GB of disk. The backend itself needs about
1.1 GB of memory, so the 1 GB machines are too small.

**From the laptop, in Git Bash:**

```bash
deploy/send-to-server.sh ubuntu@<address> <path of the SSH key>
```

It copies the code and the models, copies the two key files over SSH, installs Docker, builds,
starts, and prints the https address when the backend answers. Run it again after a change.

**If a change breaks it:** a version that cannot be built, or does not answer with all of its
models, is taken back by itself and the one before it runs again. The command then ends with
"The new version was NOT put in place".

- **Address:** without a domain it is `https://<address-with-dashes>.sslip.io`. With one, point
  the domain at the server and put `SITE_ADDRESS=api.example.com` in front of the command.
- **Keys:** `backend/.env` and `backend/serviceAccountKey.json` are never in git or in the image.
  On the server they are in `makharij/deploy/secrets`, readable only by the backend's own user.
- **Packages:** `backend/requirements-server.txt` holds the exact versions the tests pass with.
  Change it together with `backend/requirements.txt`.
- **The app:** build it with `--dart-define=API_BASE_URL=https://<address>`.

On the server, in `makharij/deploy`: `sudo docker compose logs -f api` shows what it is doing,
`sudo docker compose restart api` restarts it,
`sudo docker compose logs --no-log-prefix --since 24h api | python3 latency.py` says how slow it is
(p95: 95 of 100 requests were faster), `sudo docker compose down` stops it.

**The database copy:** with the three `B2_` values in `backend/.env`, the server sends a copy of
Firestore to Backblaze B2 every night at 3 (Pakistan). `sudo docker compose exec api python -m
app.backup` makes one now, `journalctl -t makharij-backup` shows how the last ones went, and
`python -m app.backup --restore <file>` says what a copy holds; with `--write` it puts it back.

A copy still holds whoever deleted their account since it was made. Before the copies start, give the
bucket a lifecycle rule that deletes files after 30 days, and say so on the privacy page
(`legal_screen.dart`, then `test/site_pages_test.dart`). After putting a copy back, delete those
accounts again.

**Running since 2026-12-24:** AWS free plan, Mumbai (ap-south-1), server `makharij-api`,
c7i-flex.large, Ubuntu 26.04, fixed address 13.206.9.83, at https://13-206-9-83.sslip.io.
The fixed address (Elastic IP) keeps the app's address the same when the server is stopped and
started again; after a restart the backend was back by itself in 25 seconds.

Measured there with recordings sent at the speed of the voice, from Pakistan:

| Reciting at once | Voice reached the server late by (middle / worst) | Result after "stop" |
|---|---|---|
| 1 | 0.2 s / 0.5 s | 2.4 s |
| 2 | 0.2 s / 1.3 s | 4.6-4.8 s |
| 4 | 0.2 s / 0.5 s | 6.0-6.8 s |
| 8 | 1.6 s / 6.3 s | 12-22 s |

So about four people at once. With more people the mistakes are also marked in fewer, later
steps. 18 clips (215 words) judged on the laptop and on the server got the same verdicts.
