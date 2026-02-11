# awsMule

Spin up disposable Ubuntu EC2 instances in two modes: **ssh** (password-auth tunnel) and **tcp** (key-only with an arbitrary open port). Each instance gets its own Terraform workspace so they can coexist and be destroyed independently.

## Prerequisites

- Terraform (>= 1.0)
- AWS CLI v2 with a configured profile
- Active SSO session (`aws sso login --profile <your-profile>`)
- An EC2 key pair in the target AWS region

## Configuration

Edit `variables.tf` and set these defaults before first use:

### Must change

| Variable | Line | What to set |
|---|---|---|
| `aws_profile` | `variables.tf:61` | Your AWS CLI profile name (the `--profile` value you use with `aws sso login`) |
| `key_pair_name` | `variables.tf:31` | Name of an EC2 key pair in your AWS account/region |
| `allowed_ip` | `variables.tf:9` | Your public IP in CIDR notation, e.g. `"203.0.113.10/32"` |

### May need to change (region-dependent)

| Variable | Line | What to set |
|---|---|---|
| `ami_id` | `variables.tf:55` | Default is a us-west-2 Ubuntu 22.04 AMI. If deploying to another region, find the correct AMI at https://cloud-images.ubuntu.com/locator/ec2/ |
| `aws_region` | `variables.tf:67` | Change if deploying outside `us-west-2` |

## Usage

### Building an instance

```
./build.sh <mode> [-p port] <instance-name> [additional-ip ...]
```

**ssh mode** -- creates a password-auth `ssh` user on a configurable port (default 22):

```bash
./build.sh ssh acmeMule
./build.sh ssh -p 2222 acmeMule
./build.sh ssh -p 2222 acmeMule 100.1.1.2
```

**tcp mode** -- key-only instance; opens an arbitrary TCP port (`-p` required). SSH management stays on port 22 and is restricted to your primary IP:

```bash
./build.sh tcp -p 8080 testTCP
./build.sh tcp -p 443 testTCP 10.0.0.0/24 192.168.1.0/24
```

Additional IPs/CIDRs passed after the instance name are added to the security group. Bare IPs are automatically suffixed with `/32`.

> **Note:** The instance may take 1-2 minutes for user_data provisioning to complete. Wait before attempting to connect.

### Destroying instances

```bash
./destroy.sh <name>                # destroy one instance
./destroy.sh alpha beta gamma      # destroy several at once
./destroy.sh --all                 # destroy all active instances (prompts for confirmation)
./destroy.sh -l                    # list all active instances
```

## Modes explained

### ssh

- Creates a user named `ssh` with a randomly generated passphrase (printed after build).
- The SSH port defaults to 22 but can be changed with `-p`.
- Connect with: `ssh ssh@<public-ip>` (or `ssh -p <port> ssh@<public-ip>`).
- The `ssh` user has no sudo privileges.

### tcp

- Key-only authentication; no password user is created.
- Opens an arbitrary TCP port specified with `-p` from your allowed IP(s).
- SSH management on port 22 is restricted to the primary `allowed_ip` only.
- Connect with: `ssh ubuntu@<public-ip>` (uses your EC2 key pair).

## Project structure

| File | Purpose |
|---|---|
| `build.sh` | CLI to create instances (handles workspaces, password generation, Terraform apply) |
| `destroy.sh` | CLI to tear down instances by name, in bulk, or `--all` |
| `main.tf` | Terraform resources: provider, security group, EC2 instance |
| `variables.tf` | All configurable variables with defaults |
| `outputs.tf` | Exports `public_ip` and `instance_id` after apply |
| `user_data.sh.tftpl` | Cloud-init template that configures SSHD based on mode |
| `.instances` | Auto-generated tracker file used by the build/destroy scripts |
