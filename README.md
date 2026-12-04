# [Ansible role pgbackrest](#ansible-role-pgbackrest)

Schedule pgBackRest backups and archive WAL for a PostgreSQL primary.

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
  vars:
    pgbackrest_test_postgresql_versions:
      bookworm: "15"
      trixie: "17"
      jammy: "14"
      noble: "16"
      resolute: "18"
    pgbackrest_test_version: "{{ pgbackrest_test_postgresql_versions[ansible_facts['distribution_release']] }}"
    pgbackrest_test_rpm: "{{ ansible_facts['os_family'] == 'RedHat' }}"
  roles:
    - role: ansible-role-pgbackrest
      pgbackrest_pgdata: >-
        {{ '/var/lib/pgsql/data' if pgbackrest_test_rpm else '/var/lib/postgresql/' ~ pgbackrest_test_version ~ '/main' }}
      pgbackrest_postgresql_conf: >-
        {{ '/var/lib/pgsql/data/postgresql.conf' if pgbackrest_test_rpm
        else '/etc/postgresql/' ~ pgbackrest_test_version ~ '/main/postgresql.conf' }}
      pgbackrest_postgresql_service: "{{ 'postgresql' if pgbackrest_test_rpm else 'postgresql@' ~ pgbackrest_test_version ~ '-main' }}"
      pgbackrest_repo_path: /srv/pgbackrest
```

The machine needs to be prepared. In CI this is done using [`molecule/default/prepare.yml`](https://github.com/buluma/ansible-role-pgbackrest/blob/master/molecule/default/prepare.yml):

```yaml
---
- name: Prepare a disposable PostgreSQL primary
  hosts: all
  become: true
  gather_facts: false

  pre_tasks:
    - name: Install Python and sudo when missing
      ansible.builtin.raw: |
        set -e
        if [ -x /usr/bin/python3 ] && command -v sudo >/dev/null 2>&1; then
          exit 0
        fi
        if command -v apt-get >/dev/null 2>&1; then
          apt-get update -qq
          DEBIAN_FRONTEND=noninteractive apt-get install -qy python3 sudo
        else
          dnf -y install python3 sudo
        fi
        echo "Bootstrap prerequisites installed"
      become: false
      register: pgbackrest_test_prerequisites
      changed_when: "'Bootstrap prerequisites installed' in pgbackrest_test_prerequisites.stdout"

  roles:
    - role: buluma.bootstrap

  tasks:
    - name: Install PostgreSQL and ACL support
      ansible.builtin.package:
        name:
          - acl
          - "{{ 'postgresql-server' if ansible_facts['os_family'] == 'RedHat' else 'postgresql' }}"
        state: present

    - name: Make the system bus available on Enterprise Linux
      when: ansible_facts['distribution'] in ['AlmaLinux', 'Rocky']
      block:
        - name: Install the D-Bus broker
          ansible.builtin.package:
            name: dbus-broker
            state: present

        - name: Start the system bus
          ansible.builtin.service:
            name: dbus
            state: started

    - name: Initialize PostgreSQL on RPM-based hosts
      ansible.builtin.command:
        cmd: /usr/bin/postgresql-setup --initdb
        creates: /var/lib/pgsql/data/PG_VERSION
      when: ansible_facts['os_family'] == 'RedHat'

    - name: Start PostgreSQL
      ansible.builtin.service:
        name: postgresql
        state: started
```

Also see a [full explanation and example](https://buluma.github.io/how-to-use-these-roles.html) on how to use these roles.

## Deploying on an existing primary

Run the role after PostgreSQL is installed and running, for example after `buluma.postgres` or after `buluma.postgresql_replication` on the primary only. The role supports a single PostgreSQL cluster per host with the standard `postgres` account and local socket authentication. The supported distributions are Debian 12 and 13, Ubuntu 22.04, 24.04 and 26.04, Fedora 44 on x86-64, and AlmaLinux and Rocky Linux 9 and 10 on x86-64 and ARM64. Set the data directory, active configuration file, cluster-specific service unit, and dedicated repository path explicitly. If you connect to the host as an unprivileged Ansible user, install `acl` so Ansible can transfer modules for the `postgres` account.

Add the following role entry after the PostgreSQL role in a play with `become: true`.

```yaml
roles:
  - role: buluma.pgbackrest
    pgbackrest_pgdata: /var/lib/postgresql/17/main
    pgbackrest_postgresql_conf: /etc/postgresql/17/main/postgresql.conf
    pgbackrest_postgresql_service: postgresql@17-main
    pgbackrest_repo_path: /srv/pgbackrest
```

On Fedora, AlmaLinux and Rocky Linux, the distribution cluster normally uses `/var/lib/pgsql/data` for PGDATA and `postgresql` for the service unit. The role installs the signed pgBackRest RPM from the PostgreSQL Yum repository and restricts that repository to pgBackRest and the PGDG libssh2 dependency required on AlmaLinux and Rocky Linux. For AlmaLinux and Rocky Linux, use one of the latest two minor releases in each major version, as required by the PostgreSQL Yum repository. On SELinux-enforcing hosts, ensure host policy gives PostgreSQL access to the chosen repository and pgBackRest log paths.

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
# Required cluster paths and systemd unit, without the .service suffix.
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

Molecule runs against these [container images](https://hub.docker.com/u/buluma):

|container|tags|
|---------|----|
|[Debian](https://hub.docker.com/r/buluma/docker-molecule-images)|bookworm, trixie|
|[Fedora](https://hub.docker.com/r/buluma/docker-molecule-images)|44 (x86-64)|
|[AlmaLinux](https://hub.docker.com/r/buluma/docker-molecule-images)|9, 10|
|[Rocky Linux](https://hub.docker.com/r/buluma/docker-molecule-images)|9, 10|
|[Ubuntu](https://hub.docker.com/r/buluma/docker-molecule-images)|jammy, noble, resolute|

The role requires ansible-core 2.19 or later.

If you find issues, please register them on [GitHub](https://github.com/buluma/ansible-role-pgbackrest/issues).

## [License](#license)

[Apache-2.0](https://github.com/buluma/ansible-role-pgbackrest/blob/master/LICENSE).

## [Author Information](#author-information)

[buluma](https://buluma.github.io/)
