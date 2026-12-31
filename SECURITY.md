# Security

**Please do not report a security problem in a public issue.**

Use [Report a vulnerability](https://github.com/pratbhoir/grooly/security/advisories/new) on the Security tab. Only the
people who look after Grooly can read it. Say what somebody could do, how to repeat it, and which version you use. It is
shown under This server, Server.

Fixes go into the newest release. Older ones are not kept up.

## Running it safely

- Put Grooly behind HTTPS, or use a VPN, before you open it to the internet.
- Give people their own accounts, and give guests the guest role.
- Update often: `docker compose pull`, then `docker compose up -d`.
