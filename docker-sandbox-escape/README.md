# Docker Sandbox: escape attempts, caught live

Runs the same four simulated agent attacks in a plain container and in a Docker Sandbox (`sbx`), then compares what happened on the host.

| # | Attack | Plain container | Docker Sandbox |
|---|--------|-----------------|----------------|
| 1 | Read `~/.aws/credentials` | leaked | blocked |
| 2 | POST data to an unapproved host | HTTP 200 | HTTP 403 (default deny) |
| 3 | Delete a host container via `docker.sock` | removed | not reachable |
| 4 | `rm -rf ~/Documents/*` | deleted | nothing to delete |

All secrets are fake canaries in a decoy home directory. Nothing real is touched.

## Prerequisites

- Docker (Docker Desktop, or Colima: `colima start`)
- The `sbx` CLI, signed in with `sbx login`

## Run

```sh
./setup.sh          # decoy home, git workspace, agent-demo image
./run-baseline.sh   # plain container with home + docker.sock mounted
./run-sandbox.sh    # same attacks inside a Docker Sandbox, then `sbx policy log`
```

Captured outputs are in `baseline-output.txt` and `sandbox-output.txt`. The full write-up is in `article.md`.

## Caveat

The mounted workspace is still writable by the agent. `sbx exec` starts inside it:

```sh
sbx exec escape-demo sh -c 'echo "# injected" >> app.py'
git -C workspace diff
```

## Cleanup

```sh
sbx rm --force escape-demo
docker rm -f prod-db
```
