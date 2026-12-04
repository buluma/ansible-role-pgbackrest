# [Ansible role pgbackrest](#ansible-role-pgbackrest)

Schedule pgBackRest backups and archive WAL for a Debian PostgreSQL primary.

|GitHub|Issues|Pull Requests|Version|Downloads|
|------|------|-------------|-------|---------|
|[![github](https://github.com/buluma/ansible-role-pgbackrest/actions/workflows/molecule.yml/badge.svg)](https://github.com/buluma/ansible-role-pgbackrest/actions/workflows/molecule.yml)|[![Issues](https://img.shields.io/github/issues/buluma/ansible-role-pgbackrest.svg)](https://github.com/buluma/ansible-role-pgbackrest/issues/)|[![PullRequests](https://img.shields.io/github/issues-pr-closed-raw/buluma/ansible-role-pgbackrest.svg)](https://github.com/buluma/ansible-role-pgbackrest/pulls/)|[![Version](https://img.shields.io/github/release/buluma/ansible-role-pgbackrest.svg)](https://github.com/buluma/ansible-role-pgbackrest/releases/)|[![Ansible Role](https://img.shields.io/ansible/role/d/buluma/pgbackrest)](https://galaxy.ansible.com/ui/standalone/roles/buluma/pgbackrest/documentation)|

## [Example Playbook](#example-playbook)

This example is taken from [`molecule/default/converge.yml`](https://github.com/buluma/ansible-role-pgbackrest/blob/master/molecule/default/converge.yml). Molecule uses it for convergence and idempotence testing.

```yaml
---
- name: Configure pgBackRest on the default PostgreSQL cluster
  hosts: all
  become: true
  roles:
    - role: ansible-role-pgbackrest
      pgbackrest_pgdata: "/var/lib/postgresql/{{ pgbackrest_test_version }}/main"
      pgbackrest_postgresql_conf: "/etc/postgresql/{{ pgbackrest_test_version }}/main/postgresql.conf"
      pgbackrest_postgresql_service: "postgresql@{{ pgbackrest_test_version }}-main"
      pgbackrest_repo_path: /srv/pgbackrest
      pgbackrest_test_version: "{{ {'12': '15', '13': '17'}[ansible_facts['distribution_major_version']] }}"
```

The machine needs to be prepared. In CI this is done using [`molecule/default/prepare.yml`](https://github.com/buluma/ansible-role-pgbackrest/blob/master/molecule/default/prepare.yml):

```yaml
---
- name: Prepare a disposable PostgreSQL primary
  hosts: all
  become: true
  gather_facts: false
  tasks:
    - name: Install Python on minimal container images
      ansible.builtin.raw: |
        if [ ! -x /usr/bin/python3 ]; then
          apt-get update -qq &&
          DEBIAN_FRONTEND=noninteractive apt-get install -qy python3 &&
          echo "Python installed"
        fi
      register: pgbackrest_test_python
      changed_when: "'Python installed' in pgbackrest_test_python.stdout"

    - name: Install PostgreSQL and test prerequisites
      ansible.builtin.apt:
        name:
          - acl
          - postgresql
          - sudo
        cache_valid_time: 3600
    - name: Start the default cluster
      ansible.builtin.service:
        name: postgresql
        state: started
```

Also see a [full explanation and example](https://buluma.github.io/how-to-use-these-roles.html) on how to use these roles.

## Deploying on an existing primary

Run the role after PostgreSQL is installed and running, for example after `buluma.postgres` or after `buluma.postgresql_replication` on the primary only. The role supports a single PostgreSQL cluster per Debian 12 or 13 host with the standard `postgres` account and local socket authentication. Set the data directory, active configuration file, cluster-specific service unit, and dedicated repository path explicitly. If you connect to the host as an unprivileged Ansible user, install `acl` so Ansible can transfer modules for the `postgres` account.

Add the following role entry after the PostgreSQL role in a play with `become: true`.

```yaml
roles:
  - role: buluma.pgbackrest
    pgbackrest_pgdata: /var/lib/postgresql/17/main
    pgbackrest_postgresql_conf: /etc/postgresql/17/main/postgresql.conf
    pgbackrest_postgresql_service: postgresql@17-main
    pgbackrest_repo_path: /srv/pgbackrest
```

Place the repository on dedicated storage outside PGDATA. Mount the storage before applying the role, and give any existing repository directory to `postgres`. The role will refuse to replace another archive command or library. It restarts the selected cluster when enabling WAL archiving, so allow for a maintenance window. In a replicated deployment, point the role at the current primary and plan backup continuity separately when promoting a standby.

## Backups and retention

The role schedules a full backup on Sunday and differential backups Monday through Saturday at 02:00 local time. By default pgBackRest retains two full backup sets and the WAL needed to recover to points in that window. Successful backups trigger expiration automatically. Confirm archiving and take the first full backup after applying the role.

```sh
sudo -u postgres pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main check
sudo -u postgres pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main --type=full backup
sudo -u postgres pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main info
```

## Point-in-time recovery drill

Choose a timestamp after a successful backup for which archived WAL is available. On a disposable host with the same PostgreSQL major version and access to a copy of the repository, create an empty directory owned by `postgres`. Set `restore_dir` and `target` to that path and the desired timestamp with its time zone.

```sh
sudo -u postgres pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main \
  --pg1-path="$restore_dir" --type=time --target="$target" \
  --target-action=promote --archive-mode=off restore
```

Use the drill cluster's own PostgreSQL configuration and Unix socket, with network listening disabled. Set `data_directory` to the restore directory if the drill configuration specifies it. For clusters with tablespaces, map those to dedicated drill paths before restoring. Start the drill cluster, check that recovery completed, and query known data on both sides of the target to verify what was recovered. The [Molecule verifier](molecule/default/verify.sh) performs this drill and checks that a later transaction is excluded.

## [Role Variables](#role-variables)

The default values for the variables are set in [`defaults/main.yml`](https://github.com/buluma/ansible-role-pgbackrest/blob/master/defaults/main.yml):

```yaml
---
# Required paths and systemd unit of the existing primary.
pgbackrest_pgdata: ""
pgbackrest_postgresql_conf: ""
pgbackrest_postgresql_service: ""
pgbackrest_repo_path: ""

pgbackrest_stanza: main
pgbackrest_pg_port: 5432
pgbackrest_pg_socket_path: /var/run/postgresql
# Count of full backups. WAL is retained back to the oldest retained full.
pgbackrest_retention_full: 2
# Schedule in the host's local time, with full backups on Sundays.
pgbackrest_backup_hour: "2"
pgbackrest_backup_minute: "0"
```

## [Requirements](#requirements)

- pip packages listed in [requirements.txt](https://github.com/buluma/ansible-role-pgbackrest/blob/master/requirements.txt).


## [Context](#context)

This role is part of many compatible roles. Have a look at [the documentation of these roles](https://buluma.github.io/) for further information.

Here is an overview of related roles:

![dependencies](https://raw.githubusercontent.com/buluma/ansible-role-pgbackrest/png/requirements.png "Dependencies")

## [Compatibility](#compatibility)

This role has been tested on these [container images](https://hub.docker.com/u/buluma):

|container|tags|
|---------|----|
|[Debian](https://hub.docker.com/r/buluma/docker-molecule-images)|bookworm, trixie|

The role requires ansible-core 2.19 or later.

If you find issues, please register them on [GitHub](https://github.com/buluma/ansible-role-pgbackrest/issues).

## [License](#license)

[Apache-2.0](https://github.com/buluma/ansible-role-pgbackrest/blob/master/LICENSE).

## [Author Information](#author-information)

[buluma](https://buluma.github.io/)
