# @license   http://www.gnu.org/licenses/gpl.html GPL Version 3
# @author    OpenMediaVault Plugin Developers <plugins@omv-extras.org>
# @copyright Copyright (c) 2022-2026 openmediavault plugin developers
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <http://www.gnu.org/licenses/>.

{% set settings = salt['omv_conf.get']('conf.service.kvm') %}
{% set config = salt['omv_conf.get']('conf.service.kvm.job') %}
{% set has_ipv6_default = 'default' in salt['cmd.run']('ip -6 route') %}

configure_kvm_scheduled_jobs:
  file.managed:
    - name: "/etc/cron.d/omv-backup-vm"
    - source:
      - salt://{{ tpldir }}/files/jobs.j2
    - template: jinja
    - context:
        jobs: {{ config | json }}
    - user: root
    - group: root
    - mode: '0644'

configure_omv_backup_vm_logrotate:
  file.managed:
    - name: "/etc/logrotate.d/omv-backup-vm"
    - contents: |
        /var/log/omv-backup-vm.log {
          monthly
          missingok
          rotate 12
          compress
          notifempty
        }
    - user: root
    - group: root
    - mode: '0644'

configure_omv_virsh_command_logrotate:
  file.managed:
    - name: "/etc/logrotate.d/omv-virsh-command"
    - contents: |
        /var/log/omv-virsh-command.log {
          monthly
          missingok
          rotate 12
          compress
          notifempty
        }
    - user: root
    - group: root
    - mode: '0644'

{% if not salt['environ.get']('DPKG_MAINTSCRIPT_PACKAGE', '') %}
kvm_install_packages:
  pkg.installed:
    - pkgs:
      - openmediavault-cterm: '>= 7.8.5'
{% endif %}

configure_ip_forward:
  file.managed:
    - name: /etc/sysctl.d/ip_forward.conf
    - contents: |
        net.ipv4.ip_forward=1
        {% if has_ipv6_default %}
        net.ipv6.conf.all.forwarding=1
        {% endif %}
    - user: root
    - group: root
    - mode: '0644'

apply_ip_forward:
  cmd.run:
    - name: sysctl -p /etc/sysctl.d/ip_forward.conf
    - onchanges:
      - file: configure_ip_forward

configure_macvlan_module:
  file.managed:
    - name: /etc/modules-load.d/macvlan.conf
    - contents: |
        macvlan
    - user: root
    - group: root
    - mode: '0644'

load_macvlan_module:
  cmd.run:
    - name: modprobe macvlan
    - unless: lsmod | grep -q macvlan

configure_qemu_vnc_listen:
  file.replace:
    - name: /etc/libvirt/qemu.conf
    - pattern: '#vnc_listen = .*'
    - repl: 'vnc_listen = "0.0.0.0"'
    - onlyif: test -f /etc/libvirt/qemu.conf

configure_qemu_nvram:
  cmd.run:
    - name: |
        line=$(grep -n 'nvram = \[' /etc/libvirt/qemu.conf | cut -d":" -f1)
        line2=$((line+6))
        sed -i "${line},${line2} s/#//" /etc/libvirt/qemu.conf
    - onlyif: grep -q '^#nvram = \[' /etc/libvirt/qemu.conf

disable_ksm_service:
  service.dead:
    - name: ksm
    - enable: False
    - onlyif: test ! -f /sys/kernel/mm/ksm/run


{% set pool_mounts = salt['cmd.shell']("pools=$(timeout 15 virsh -q pool-list --all --name 2>/dev/null) || { echo POOLS_UNKNOWN; exit 0; }; for p in $pools; do path=$(timeout 15 virsh pool-dumpxml \"$p\" --xpath '//target/path/text()' 2>/dev/null); [ -n \"$path\" ] || continue; mp=$(findmnt -no TARGET --target \"$path\" 2>/dev/null); [ -n \"$mp\" ] && [ \"$mp\" != \"/\" ] || continue; systemd-escape -p --suffix=mount \"$mp\"; done | sort -u | paste -sd' '") %}

{% if pool_mounts == 'POOLS_UNKNOWN' %}
libvirtd_wait_for_pools:
  test.succeed_without_changes:
    - name: "libvirtd not responding; leaving waitForPools.conf unchanged"
{% elif pool_mounts | length > 0 %}
libvirtd_wait_for_pools:
  file.managed:
    - name: /etc/systemd/system/libvirtd.service.d/waitForPools.conf
    - contents: |
        [Unit]
        After={{ pool_mounts }}
        Wants={{ pool_mounts }}
    - user: root
    - group: root
    - mode: '0644'
    - makedirs: True
{% else %}
libvirtd_wait_for_pools:
  file.absent:
    - name: /etc/systemd/system/libvirtd.service.d/waitForPools.conf
{% endif %}

{% if settings.startdelay | int > 0 %}
libvirtd_start_delay:
  file.managed:
    - name: /etc/systemd/system/libvirtd.service.d/startDelay.conf
    - contents: |
        [Service]
        ExecStartPre=/bin/sleep {{ settings.startdelay | int }}
        TimeoutStartSec={{ settings.startdelay | int + 90 }}
    - user: root
    - group: root
    - mode: '0644'
    - makedirs: True
{% else %}
libvirtd_start_delay:
  file.absent:
    - name: /etc/systemd/system/libvirtd.service.d/startDelay.conf
{% endif %}

libvirtd_dropins_reload:
  cmd.run:
    - name: systemctl daemon-reload
    - onchanges:
      - libvirtd_wait_for_pools
      - file: libvirtd_start_delay

libvirtd_service:
  service.running:
    - name: libvirtd
    - enable: True
    - require:
      - cmd: libvirtd_dropins_reload
    - watch:
      - file: configure_qemu_vnc_listen
      - cmd: configure_qemu_nvram
      - file: configure_kvm_console_libvirt_hook

kvm_web_user:
  user.present:
    - name: openmediavault-kvmweb
    - system: True
    - createhome: False
    - shell: /usr/sbin/nologin
    - usergroup: True

kvm_monitor_db_dir:
  file.directory:
    - name: /var/lib/openmediavault/kvm
    - makedirs: True
    - user: root
    - group: root
    - mode: '0755'

configure_kvm_monitor_service:
  file.managed:
    - name: /etc/systemd/system/omv-kvm-monitor.service
    - contents: |
        [Unit]
        Description=OMV KVM Monitoring Daemon
        After=network.target libvirtd.service
        Wants=libvirtd.service

        [Service]
        Type=simple
        ExecStart=/usr/sbin/omv-kvm-monitor
        Restart=on-failure
        RestartSec=10
        StandardOutput=journal
        StandardError=journal

        [Install]
        WantedBy=multi-user.target
    - user: root
    - group: root
    - mode: '0644'

omv_kvm_monitor_systemd_reload:
  module.run:
    - name: service.systemctl_reload
    - onchanges:
      - file: configure_kvm_monitor_service

configure_kvm_monitor_config:
  file.managed:
    - name: /etc/omv-kvm-monitor.conf
    - contents: |
        {{ {
          'db_path': settings.monitor_dbpath,
          'collect_interval': settings.monitor_collect_interval,
          'detail_retention_hours': settings.monitor_detail_retention_hours,
          'summary_retention_days': settings.monitor_summary_retention_days
        } | tojson }}
    - user: root
    - group: root
    - mode: '0644'

{% if settings.lxc %}
lxc_service:
  service.running:
    - name: lxc
    - enable: True
{% else %}
lxc_service:
  service.dead:
    - name: lxc
    - enable: False
{% endif %}

{% if settings.lxcnet %}
lxcnet_service:
  service.running:
    - name: lxc-net
    - enable: True
{% else %}
lxcnet_service:
  service.dead:
    - name: lxc-net
    - enable: False
{% endif %}

{% if settings.monitor_enable %}
omv_kvm_monitor_service:
  service.running:
    - name: omv-kvm-monitor
    - enable: True
    - watch:
      - file: configure_kvm_monitor_service
      - file: configure_kvm_monitor_config
{% else %}
omv_kvm_monitor_service:
  service.dead:
    - name: omv-kvm-monitor
    - enable: False
{% endif %}

configure_kvm_monitor_nginx:
  file.managed:
    - name: /etc/nginx/openmediavault-webgui.d/kvm-monitor.conf
    - contents: |
        # Web UI administrators only (see kvm-console.conf). The monitor's
        # POST endpoints are only for the KVM RPC service, which calls the
        # daemon directly on 127.0.0.1:8889.
        location /kvm-monitor/ {
            auth_request       /kvm-console/auth;
            error_page         401 = @kvm_console_denied;
            limit_except GET {
                deny all;
            }
            proxy_pass         http://127.0.0.1:8889/;
            proxy_set_header   Host $host;
            proxy_set_header   X-Real-IP $remote_addr;
            proxy_read_timeout 30s;
        }
    - user: root
    - group: root
    - mode: '0644'

# Web consoles (noVNC and spice-html5).
#
# One websockify service listens on a unix socket that only nginx can reach.
# nginx serves the console pages and proxies the websocket under /kvm-console/
# after checking for a web UI administrator session (auth.php). The console
# to connect to is chosen by a token that omv-kvm-console writes when a
# console is started and removes when it is stopped, has been idle for
# console_idle_timeout minutes, or its VM stops (libvirt hook).

{% set console_idle_timeout = settings.console_idle_timeout | default(30) | int %}
{% set novnc_script_hashes = salt['cmd.shell']('/usr/sbin/omv-kvm-console csp-hash /usr/share/novnc/vnc.html 2>/dev/null || true').split() | join(' ') %}

{# Headers for the console pages. Locations with their own add_header do not
   inherit the server's, so all of them are repeated here. #}
{% macro kvm_console_headers(script_src) -%}
add_header Content-Security-Policy "default-src 'self'; script-src {{ script_src }}; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self' ws://$http_host wss://$http_host; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'self';" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "no-referrer" always;
{%- endmacro %}

# Consoles of earlier versions: one websockify per console on ports 8081+
# and 8091+, reachable without authentication.
remove_legacy_kvm_consoles:
  cmd.run:
    - name: "pkill -f 'websockify --daemon .*--web /usr/share/(novnc|spice-html5)/' ; rm -rf /run/kvmweb ; true"
    - onlyif: "test -d /run/kvmweb || pgrep -f 'websockify --daemon .*--web /usr/share/(novnc|spice-html5)/'"

configure_kvm_console_tmpfiles:
  file.managed:
    - name: /etc/tmpfiles.d/omv-kvm-console.conf
    - contents: |
        d /run/omv-kvm-console        0755 root                  root                  -
        d /run/omv-kvm-console/tokens 0750 root                  openmediavault-kvmweb -
        d /run/omv-kvm-console/vms    0700 root                  root                  -
        d /run/omv-kvm-console/sock   0750 openmediavault-kvmweb www-data              -
    - user: root
    - group: root
    - mode: '0644'
    - require:
      - user: kvm_web_user

apply_kvm_console_tmpfiles:
  cmd.run:
    - name: systemd-tmpfiles --create /etc/tmpfiles.d/omv-kvm-console.conf
    - onchanges:
      - file: configure_kvm_console_tmpfiles

configure_kvm_console_service:
  file.managed:
    - name: /etc/systemd/system/omv-kvm-console.service
    - contents: |
        [Unit]
        Description=openmediavault KVM web console proxy
        After=network.target

        [Service]
        Type=simple
        User=openmediavault-kvmweb
        Group=openmediavault-kvmweb
        ExecStartPre=+/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/omv-kvm-console.conf
        ExecStart=/usr/bin/websockify --token-plugin TokenFileName --token-source /run/omv-kvm-console/tokens --unix-listen /run/omv-kvm-console/sock/websockify.sock --unix-listen-mode 666
        Restart=on-failure
        RestartSec=5
        NoNewPrivileges=yes
        PrivateTmp=yes
        ProtectHome=yes
        ProtectSystem=strict
        ReadWritePaths=/run/omv-kvm-console/sock

        [Install]
        WantedBy=multi-user.target
    - user: root
    - group: root
    - mode: '0644'

configure_kvm_console_expire_service:
  file.managed:
    - name: /etc/systemd/system/omv-kvm-console-expire.service
    - contents: |
        [Unit]
        Description=Stop idle openmediavault KVM web consoles

        [Service]
        Type=oneshot
        ExecStart=/usr/sbin/omv-kvm-console expire {{ console_idle_timeout }}
        LogLevelMax=notice
    - user: root
    - group: root
    - mode: '0644'

configure_kvm_console_expire_timer:
  file.managed:
    - name: /etc/systemd/system/omv-kvm-console-expire.timer
    - contents: |
        [Unit]
        Description=Stop idle openmediavault KVM web consoles

        [Timer]
        OnCalendar=minutely
        AccuracySec=10s

        [Install]
        WantedBy=timers.target
    - user: root
    - group: root
    - mode: '0644'

kvm_console_systemd_reload:
  module.run:
    - name: service.systemctl_reload
    - onchanges:
      - file: configure_kvm_console_service
      - file: configure_kvm_console_expire_service
      - file: configure_kvm_console_expire_timer

kvm_console_service:
  service.running:
    - name: omv-kvm-console
    - enable: True
    - require:
      - module: kvm_console_systemd_reload
      - cmd: remove_legacy_kvm_consoles
    - watch:
      - file: configure_kvm_console_service

{% if console_idle_timeout > 0 %}
kvm_console_expire_timer:
  service.running:
    - name: omv-kvm-console-expire.timer
    - enable: True
    - require:
      - module: kvm_console_systemd_reload
    - watch:
      - file: configure_kvm_console_expire_timer
{% else %}
kvm_console_expire_timer:
  service.dead:
    - name: omv-kvm-console-expire.timer
    - enable: False
{% endif %}

# Stop a VM's web consoles when the VM stops. libvirtd only picks up new hook
# scripts when it starts, so libvirtd_service watches this file.
configure_kvm_console_libvirt_hook:
  file.managed:
    - name: /etc/libvirt/hooks/qemu.d/omv-kvm-console
    - contents: |
        #!/bin/sh
        # openmediavault-kvm: stop the web consoles of a VM that has stopped.
        case "$2" in
            release) /usr/sbin/omv-kvm-console stop "$1" >/dev/null 2>&1 ;;
        esac
        exit 0
    - user: root
    - group: root
    - mode: '0755'
    - makedirs: True

configure_kvm_console_nginx:
  file.managed:
    - name: /etc/nginx/openmediavault-webgui.d/kvm-console.conf
    - contents: |
        # Session check: 204 for a logged-in web UI administrator, else 401.
        location = /kvm-console/auth {
            internal;
            fastcgi_pass unix:/run/php/php8.4-fpm-openmediavault-webgui.sock;
            include fastcgi.conf;
            fastcgi_param SCRIPT_FILENAME /usr/share/openmediavault-kvm/console/auth.php;
            fastcgi_param SCRIPT_NAME /kvm-console/auth;
            fastcgi_param CONTENT_LENGTH "";
            fastcgi_pass_request_body off;
        }

        location @kvm_console_denied {
            return 302 /;
        }

        # spice-html5: the plugin's page and script, Debian's modules.
        location = /kvm-console/spice/spice.html {
            auth_request /kvm-console/auth;
            error_page 401 = @kvm_console_denied;
            alias /usr/share/openmediavault-kvm/console/spice.html;
            {{ kvm_console_headers("'self'") | indent(12) }}
        }
        location = /kvm-console/spice/spice-console.js {
            auth_request /kvm-console/auth;
            error_page 401 = @kvm_console_denied;
            alias /usr/share/openmediavault-kvm/console/spice-console.js;
            {{ kvm_console_headers("'self'") | indent(12) }}
        }
        location ^~ /kvm-console/spice/ {
            auth_request /kvm-console/auth;
            error_page 401 = @kvm_console_denied;
            alias /usr/share/spice-html5/;
            # Debian's pages write URL parameters into the page unescaped.
            location ~ \.html$ {
                return 404;
            }
            {{ kvm_console_headers("'self'") | indent(12) }}
        }

        # noVNC: only vnc.html; its one inline script is allowed by hash.
        location ^~ /kvm-console/novnc/ {
            auth_request /kvm-console/auth;
            error_page 401 = @kvm_console_denied;
            alias /usr/share/novnc/;
            location ~ ^/kvm-console/novnc/(?!vnc\.html$).*\.html$ {
                return 404;
            }
            {{ kvm_console_headers("'self' " ~ novnc_script_hashes) | indent(12) }}
        }

        # Console websocket, to the VM chosen by the token in the URL.
        location = /kvm-console/websockify {
            auth_request /kvm-console/auth;
            proxy_pass http://unix:/run/omv-kvm-console/sock/websockify.sock;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_set_header Host $host;
            proxy_read_timeout 1d;
            proxy_send_timeout 1d;
            proxy_buffering off;
        }
    - user: root
    - group: root
    - mode: '0644'

reload_nginx_for_kvm_monitor:
  cmd.run:
    - name: systemctl reload nginx
    - onlyif: systemctl is-active nginx
    - onchanges:
      - file: configure_kvm_monitor_nginx
      - file: configure_kvm_console_nginx
