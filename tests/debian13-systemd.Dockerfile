# SPDX-License-Identifier: GPL-3.0-or-later
# A Debian 13 test machine with systemd as PID 1, for the tests that install the package
# (package-test.sh, upgrade-test.sh, publish-test.sh), with nginx for the HTTPS site test.
# Run it privileged, e.g.
#   docker build -t adguardhome-deb-test -f tests/debian13-systemd.Dockerfile tests
#   docker run -d --name adt --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
#     -v "$PWD:/kit" adguardhome-deb-test
#   until docker exec adt systemctl is-system-running | grep -qE 'running|degraded'; do sleep 1; done
#   docker exec adt bash /kit/tests/package-test.sh ...
# (podman: podman run -d --name adt --systemd=always --privileged -v "$PWD:/kit" adguardhome-deb-test)
FROM debian:trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus sudo adduser procps ca-certificates curl \
      gnupg gpg-agent gpgv dpkg-dev apt-utils python3 file \
      nginx openssl iproute2 \
    && rm -rf /var/lib/apt/lists/* \
    # Debian's container images forbid package scripts to start services (policy-rc.d
    # exit 101); a real machine has no such file, and the tests check that postinst starts
    # and restarts the service.
    && rm -f /usr/sbin/policy-rc.d \
    && systemctl mask systemd-logind.service getty.target console-getty.service \
         systemd-networkd-wait-online.service
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
