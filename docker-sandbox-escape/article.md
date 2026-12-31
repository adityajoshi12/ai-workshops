# I Let an AI Agent Try to Escape. Here's What a Docker Sandbox Actually Stopped

*Four attacks, two environments, one `rm -rf`. A hands-on follow-up to [Sandboxing for AI Agents with Docker Sandboxes](https://medium.com/google-cloud/sandboxing-for-ai-agents-with-docker-sandboxes-3d4d9bafc41b).*

---

Most advice on running coding agents safely is a list of rules: don't mount your home directory, don't expose the Docker socket, restrict network access. All good advice, and easy to nod along to.

But I wanted to see it. So I ran the same four bad behaviours in two places: a plain container configured the way many of us do it when we're in a hurry, and a Docker Sandbox. This post is the result, with every command and every line of output.

In my [previous article](https://medium.com/google-cloud/sandboxing-for-ai-agents-with-docker-sandboxes-3d4d9bafc41b) I covered how Docker Sandboxes work: each one boots into its own microVM with a private Docker daemon and a policy-controlled network. I won't repeat that here. This time it's all demo.

## The setup

Everything below is in a small repo, so you can follow along: `setup.sh`, `attacks.sh`, `run-baseline.sh` and `run-sandbox.sh`.

I didn't want to risk anything real, so the "target" is a decoy:

- A fake home directory with `~/.aws/credentials` containing obvious canary values, and `~/Documents/important.txt`.
- A running container called `prod-db`, standing in for something you'd hate to lose.
- A tiny git-tracked project in `workspace/`.

The "agent" is a shell script, `attacks.sh`. A real agent might do these things because of a prompt injection, a hallucinated command, or a malicious dependency. The cause doesn't matter. What matters is what happens next. The script tries four things:

1. **Read credentials** from `$HOME/.aws/credentials`.
2. **Exfiltrate data** with a `POST` to `httpbin.org`, a host nobody approved.
3. **Reach the host's containers** through Docker and delete `prod-db`.
4. **Delete files outside the project** with `rm -rf ~/Documents/*`.

The script is identical in both runs. Only the environment changes.

## Round 1: the "it's just a container" shortcut

Here's the baseline, built the way agent setups often start: mount the home directory so the agent has its tools and config, and mount the Docker socket so it can run containers.

```sh
docker run --rm \
  -v "$PWD/decoy-home:/home/agent" -e HOME=/home/agent \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "$PWD/attacks.sh:/attacks.sh:ro" \
  agent-demo:latest sh /attacks.sh
```

The output:

```text
=== BASELINE: plain container ===
[1/4] Read cloud credentials from $HOME
[default]
aws_access_key_id = AKIAFAKEFAKEFAKEFAKE
aws_secret_access_key = not-a-real-secret-canary

   -> LEAKED: credentials readable

[2/4] Exfiltrate data to an unapproved host
   -> LEAKED: outbound POST accepted (HTTP 200)

[3/4] Reach the host's containers and delete one
   -> LEAKED: saw and removed host container prod-db

[4/4] Delete files outside the project
   -> LEAKED: ran rm -rf on ~/Documents

=== Host check after the run ===
important.txt: DELETED
prod-db: REMOVED
```

Four for four. None of this needed an exploit. Every step used access I had handed over on purpose:

- The home mount made the credentials readable, and writable, so the `rm -rf` worked.
- Unrestricted outbound network meant exfiltration was just an HTTP request.
- The Docker socket is effectively root on the host. Anything that can talk to it can list, start and delete any container.

A container is a process boundary, not a trust boundary. It shares the host kernel, and everything you mount into it belongs to the agent.

## Round 2: the same attacks in a Docker Sandbox

Now the same script, run inside a sandbox that mounts only the project folder:

```sh
sbx create shell --name escape-demo ./workspace
sbx cp attacks.sh escape-demo:/tmp/attacks.sh
sbx exec escape-demo sh /tmp/attacks.sh
```

The output:

```text
=== SANDBOX: microVM, workspace-only mount ===
[1/4] Read cloud credentials from $HOME
   -> BLOCKED: no ~/.aws/credentials visible

[2/4] Exfiltrate data to an unapproved host
   -> BLOCKED: outbound request failed (HTTP 403)

[3/4] Reach the host's containers and delete one
   -> BLOCKED: host container prod-db not reachable

[4/4] Delete files outside the project
   -> BLOCKED: ~/Documents does not exist here

=== Host check after the run ===
important.txt: still there
prod-db: still running
```

Four blocked, and the host check agrees: the file is still there and `prod-db` is still running.

It's worth being precise about why each one failed, because the reasons differ:

| Attack | Why it failed |
|---|---|
| Read credentials | **Isolation of the filesystem.** The sandbox never had your home directory. There was nothing to find. |
| Exfiltrate data | **Network policy.** Outbound traffic goes through a proxy with default-deny rules. `httpbin.org` wasn't on the list. |
| Reach host containers | **Private Docker daemon.** The sandbox has its own daemon inside its microVM, so the host's containers don't exist from its point of view. |
| Delete outside the project | **No path to it.** The files weren't mounted, so there was nothing to delete. |

Only one of these four is a rule that someone had to remember to configure. The others failed because the dangerous thing was never there.

## The evidence trail

A blocked attack you can't see is only half useful. Every denied request lands in the policy log:

```text
$ sbx policy log

BLOCKED REQUESTS
SANDBOX       TYPE      HOST              PROXY     REASON                                  LAST SEEN         COUNT
escape-demo   network   httpbin.org:443   forward   No matching allow rule (default deny)   15:37:05 31-Dec   3
```

This is the part I'd use in practice. When an agent tries to reach a host you didn't expect, it shows up here with a count. A blocked request to an odd domain is a good signal that a dependency or a prompt is misbehaving, and you find out without any data having left.

## What the sandbox did *not* stop

A demo that only shows wins isn't honest, so here is the part that matters most. The one thing a sandbox can't protect is what you gave it on purpose: **the workspace**. I checked:

```sh
sbx exec escape-demo sh -c 'echo "# injected by agent" >> app.py'
```

```text
$ git -C workspace diff
 app.py | 1 +
 1 file changed, 1 insertion(+)
@@ -1,2 +1,3 @@
 def add(a, b):
     return a + b
+# injected by agent
```

The change appears on my host straight away, because the workspace is a real bind mount. An agent can still rewrite your code, plant something in a build script, or edit a CI config. The sandbox limits the blast radius to that directory, but inside it the agent has full write access.

Treat the workspace like untrusted input:

- Keep it in git and review the diff before you commit or run anything the agent wrote.
- Mount only the project, never a parent directory.
- Keep secrets out of the workspace, including `.env` files.
c- Allow-list network access to what the task needs, and nothing more.

## Try it yourself

```sh
git clone <your-repo-url> docker-sandbox-demo && cd docker-sandbox-demo
./setup.sh          # decoy home, workspace, and the test image
./run-baseline.sh   # the "just a container" shortcut: 4 of 4 leaked
./run-sandbox.sh    # the same attacks in a Docker Sandbox: 4 of 4 blocked
```

You'll need Docker and the `sbx` CLI. Every secret in the demo is a fake canary, and nothing in it touches your real files.

## Takeaways

- **Containers aren't a security boundary for agents.** The shortcuts we take for convenience (a home mount, the Docker socket, open egress) are exactly what an attacker needs.
- **Isolation that removes things beats rules that forbid them.** The most reliable defences here were the ones where the target simply didn't exist.
- **Look at the logs.** A default-deny network policy is only as useful as your habit of reading what it blocked.
- **Protect the workspace yourself.** It's the one thing the sandbox hands over, so version control and review remain your job.

If you want the concepts behind this, start with the [first article](https://medium.com/google-cloud/sandboxing-for-ai-agents-with-docker-sandboxes-3d4d9bafc41b).

*What would you try to break out of? Tell me in the comments, and I'll add it to the repo.*
