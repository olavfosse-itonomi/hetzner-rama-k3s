#!/bin/bash
set -euo pipefail

ZK_VERSION="3.9.4"
ZK_DIR="/opt/zookeeper"
ZK_DATA_DIR="/var/lib/zookeeper"

# Wait for cloud-init apt to finish
while fuser /var/lib/apt/lists/lock /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  sleep 5
done

# Install Java
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq openjdk-25-jre-headless

# Download and extract ZooKeeper
mkdir -p "${ZK_DIR}" "${ZK_DATA_DIR}"
cd /tmp
curl -sSL "https://dlcdn.apache.org/zookeeper/zookeeper-${ZK_VERSION}/apache-zookeeper-${ZK_VERSION}-bin.tar.gz" -o zookeeper.tar.gz
tar xzf zookeeper.tar.gz -C "${ZK_DIR}" --strip-components=1
rm -f zookeeper.tar.gz

# Write zoo.cfg
cat > "${ZK_DIR}/conf/zoo.cfg" <<'ZOOCFG'
tickTime=2000
initLimit=10
syncLimit=5
dataDir=/var/lib/zookeeper
clientPort={{ zk_client_port }}
{% for server in zk_servers %}
server.{{ loop.index }}={{ server }}:2888:3888
{% endfor %}
ZOOCFG

# Write myid
echo "{{ zk_myid }}" > "${ZK_DATA_DIR}/myid"

# Create systemd unit
cat > /etc/systemd/system/zookeeper.service <<'EOF'
[Unit]
Description=Apache ZooKeeper
After=network.target

[Service]
Type=simple
User=root
Environment="JAVA_HOME=/usr/lib/jvm/java-25-openjdk-amd64"
ExecStart=/opt/zookeeper/bin/zkServer.sh start-foreground
ExecStop=/opt/zookeeper/bin/zkServer.sh stop
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Enable and start
systemctl daemon-reload
systemctl enable zookeeper
systemctl start zookeeper
