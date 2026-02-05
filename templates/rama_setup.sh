#!/bin/bash
set -euo pipefail

RAMA_VERSION="{{ rama_version }}"
RAMA_DIR="/opt/rama"
RAMA_LOCAL_DIR="/var/lib/rama"
RAMA_ROLE="{{ rama_role }}"

# Wait for cloud-init apt to finish
while fuser /var/lib/apt/lists/lock /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  sleep 5
done

# Install Java and unzip
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq openjdk-25-jre-headless unzip

# Download and extract Rama
mkdir -p "${RAMA_DIR}" "${RAMA_LOCAL_DIR}"
cd /tmp
curl -sSL "https://redplanetlabs.s3.us-west-2.amazonaws.com/rama/rama-${RAMA_VERSION}.zip" -o rama.zip
unzip -q -o rama.zip -d "${RAMA_DIR}"
rm -f /tmp/rama.zip

# Write rama.yaml (overwrites the default shipped in the zip)
cat > "${RAMA_DIR}/rama.yaml" <<'RAMACFG'
conductor.host: "{{ conductor_host }}"
zookeeper.servers:
{% for zk in zk_servers %}
  - "{{ zk }}"
{% endfor %}
RAMACFG

# Create systemd unit
cat > "/etc/systemd/system/rama-${RAMA_ROLE}.service" <<'EOF'
[Unit]
Description=Rama {{ rama_role }}
After=network.target

[Service]
Type=simple
User=root
Environment=JAVA_HOME=/usr/lib/jvm/java-25-openjdk-amd64
WorkingDirectory=/opt/rama
ExecStart=/opt/rama/rama {{ rama_role }}
Restart=on-failure
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

# Enable and start
systemctl daemon-reload
systemctl enable "rama-${RAMA_ROLE}"
systemctl start "rama-${RAMA_ROLE}"
