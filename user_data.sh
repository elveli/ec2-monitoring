#!/bin/bash
set -e

# --- Environment Variables ---
APP_DIR="/home/ubuntu/nodejs_loki_app"
GRAFANA_DIR="$APP_DIR/config/grafana"
LOKI_DIR="$APP_DIR/config/loki"
APP_PORT=80
GRAFANA_PORT=3000
LOKI_PORT=3100

echo "Starting EC2 setup for Observability Stack..."

# --- 1. Install Docker and Docker Compose ---
apt-get update -y
apt-get upgrade -y
apt-get install -y docker.io docker-compose curl
usermod -aG docker ubuntu

# --- 2. Create Application Directory Structure ---
mkdir -p $APP_DIR
mkdir -p $GRAFANA_DIR/dashboards
mkdir -p $LOKI_DIR
chown -R ubuntu:ubuntu /home/ubuntu

# --- 3. Write Configuration Files (as ubuntu user) ---
sudo -u ubuntu sh -c "
# 3.1. Grafana Datasource Configuration (datasource.yml)
cat << 'EOF' > $GRAFANA_DIR/datasource.yml
apiVersion: 1
datasources:
- name: Loki
  type: loki
  access: proxy
  url: http://loki:$LOKI_PORT
  isDefault: true
  version: 1
  editable: true
EOF

# 3.2. Grafana Dashboard Provisioning (dashboards.yml)
cat << 'EOF' > $GRAFANA_DIR/dashboards.yml
apiVersion: 1
providers:
- name: 'Loki Log Explorer'
  orgId: 1
  folder: 'Application Logs'
  type: file
  options:
    path: /etc/grafana/provisioning/dashboards/nodejs_logs.json
EOF

# 3.3. Minimal Loki Log Explorer Dashboard JSON (Simplified for size)
cat << 'EOF' > $GRAFANA_DIR/dashboards/nodejs_logs.json
{
  \"title\": \"Node.js Logs (Minimal)\",
  \"panels\": [
    {
      \"id\": 1,
      \"type\": \"logs\",
      \"gridPos\": {\"h\": 24, \"w\": 24, \"x\": 0, \"y\": 0},
      \"targets\": [{
        \"datasource\": {\"type\": \"loki\", \"uid\": \"loki\"},
        \"expr\": \"{container=\\\"nodejs-app\\\"}\",
        \"refId\": \"A\"
      }]
    }
  ],
  \"time\": {\"from\": \"now-1h\", \"to\": \"now\"},
  \"refresh\": \"5s\",
  \"schemaVersion\": 37
}
EOF

# 3.4. Loki Configuration (loki-config.yml)
cat << 'EOF' > $LOKI_DIR/loki-config.yml
auth_enabled: false
server:
  http_listen_port: $LOKI_PORT
common:
  path_prefix: /loki/data
  replication_factor: 1
  storage_config:
    boltdb_shipper:
      active_index_directory: /loki/data/boltdb-shipper-active
      cache_location: /loki/data/boltdb-shipper-cache
      cache_ttl: 24h
    filesystem:
      directory: /loki/data/chunks
  ring:
    instance_addr: 127.0.0.1
    kvstore:
      store: inmemory
schema_config:
  configs:
    - from: 2020-10-24
      store: boltdb-shipper
      object_store: filesystem
      schema: v11
      index:
        prefix: index_
        period: 24h
EOF

# 3.5. Node.js App Server (server.js)
cat << 'EOF' > $APP_DIR/server.js
const http = require('http');
const winston = require('winston');
const logger = winston.createLogger({
    level: 'info',
    format: winston.format.json(),
    transports: [ new winston.transports.Console() ]
});
let requestCount = 0;
const server = http.createServer((req, res) => {
    requestCount++;
    const path = req.url;
    const level = (requestCount % 5 === 0) ? 'error' : 'info';
    logger.log({
        level: level,
        message: \`Request \${requestCount} for \${path}\`,
        labels: { service: 'nodejs-app', endpoint: path }
    });
    res.writeHead(200, { 'Content-Type': 'text/plain' });
    res.end(\`Hello! Request \${requestCount} logged.\n\`);
});
server.listen($APP_PORT, () => {
    logger.info('Node.js Server running.', { labels: { service: 'nodejs-app', component: 'server' } });
});
EOF

# 3.6. Node.js Dockerfile
cat << 'EOF' > $APP_DIR/Dockerfile
FROM node:20-slim
WORKDIR /usr/src/app
RUN echo '{\"name\": \"nodejs-app\", \"version\": \"1.0.0\", \"dependencies\": {\"winston\": \"^3.11.0\"}}' > package.json
RUN npm install
COPY server.js .
EXPOSE 80
CMD [ \"node\", \"server.js\" ]
EOF

# 3.7. Docker Compose File
cat << 'EOF' > $APP_DIR/docker-compose.yml
version: '3.7'

services:
  nodejs-app:
    build: .
    container_name: nodejs-app
    ports:
      - \"80:80\"
    logging:
      driver: \"json-file\"
      options: { max-size: \"10m\", max-file: \"5\" }
    networks: [logging-net]

  promtail:
    image: grafana/promtail:2.9.1
    container_name: promtail
    volumes:
      - ./config/loki/promtail-config.yml:/etc/promtail/config.yml
      - /var/log:/var/log:ro
      - /var/lib/docker/containers:/var/lib/docker/containers:ro
    command: -config.file=/etc/promtail/config.yml
    networks: [logging-net]

  loki:
    image: grafana/loki:2.9.1
    container_name: loki
    volumes:
      - ./config/loki/loki-config.yml:/etc/loki/config.yml
    command: -config.file=/etc/loki/config.yml
    ports: [\"3100:3100\"]
    networks: [logging-net]

  grafana:
    image: grafana/grafana:10.2.2
    container_name: grafana
    user: \"472\"
    ports: [\"3000:3000\"]
    volumes:
      - ./config/grafana/datasource.yml:/etc/grafana/provisioning/datasources/datasource.yml:ro
      - ./config/grafana/dashboards.yml:/etc/grafana/provisioning/dashboards/dashboards.yml:ro
      - ./config/grafana/dashboards/nodejs_logs.json:/etc/grafana/provisioning/dashboards/nodejs_logs.json:ro
    environment:
      - GF_SECURITY_ADMIN_USER=admin
      - GF_SECURITY_ADMIN_PASSWORD=admin
    depends_on: [loki]
    networks: [logging-net]

networks:
  logging-net: { driver: bridge }
EOF

# 3.8. Promtail Configuration (promtail-config.yml)
cat << 'EOF' > $LOKI_DIR/promtail-config.yml
server: { http_listen_port: 9080, grpc_listen_port: 0 }
positions: { filename: /tmp/positions.yaml }
clients:
  - url: http://loki:3100/loki/api/v1/push
scrape_configs:
- job_name: system-docker
  docker_sd_configs:
  - host: unix:///var/run/docker.sock
    refresh_interval: 5s
  relabel_configs:
  - source_labels: ['__meta_docker_container_name']
    regex: /(.+)
    target_label: 'container'
  - source_labels: ['__meta_docker_container_name']
    regex: /nodejs-app
    action: keep
  - source_labels: ['__meta_docker_log_path']
    target_label: filename
EOF

cd $APP_DIR && docker-compose build
cd $APP_DIR && docker-compose up -d
"

echo "Setup complete. Please run 'terraform apply' again."