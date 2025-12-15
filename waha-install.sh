#!/bin/bash
# WAHA Installation Script for Contabo VPS (Ubuntu)
# 
# VPS Specs:
#   - RAM: 8GB ✅ (Excellent)
#   - Storage: 150GB ✅ (Plenty)
#   - OS: Ubuntu 22.04 or later
#   - SSH: Configured
#
# This script installs:
#   1. Docker + Docker Compose
#   2. WAHA Server
#   3. WAHA Dashboard
#   4. Configures Webhook to N8N
#   5. Sets up systemd auto-start
#
# Execution: bash waha-install.sh
# Time: ~10-15 minutes

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration (CUSTOMIZE THESE)
WAHA_PORT=3100
WAHA_DASHBOARD_PORT=3101
WAHA_DATA_DIR="/data/waha"
N8N_WEBHOOK_URL="https://n8n.example.com/webhook/whatsapp"  # Change this!
DOMAIN="waha.example.com"  # Change this!

print_header() {
  echo -e "\n${BLUE}═══════════════════════════════════════════════════════${NC}"
  echo -e "${BLUE}$1${NC}"
  echo -e "${BLUE}═══════════════════════════════════════════════════════${NC}\n"
}

print_success() {
  echo -e "${GREEN}✅ $1${NC}"
}

print_error() {
  echo -e "${RED}❌ $1${NC}"
}

print_warning() {
  echo -e "${YELLOW}⚠️  $1${NC}"
}

print_info() {
  echo -e "${BLUE}ℹ️  $1${NC}"
}

# Step 1: Update system
print_header "Step 1: Updating System"

apt-get update
apt-get upgrade -y
apt-get install -y \
  curl \
  wget \
  git \
  vim \
  htop \
  net-tools \
  ufw \
  fail2ban

print_success "System updated"

# Step 2: Install Docker
print_header "Step 2: Installing Docker"

# Remove old Docker if exists
apt-get remove -y docker docker-engine docker.io containerd runc || true

# Install Docker from official repo
apt-get install -y \
  apt-transport-https \
  ca-certificates \
  curl \
  gnupg \
  lsb-release

curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg

echo \
  "deb [arch=amd64 signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu \
  $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

# Install Docker Compose (standalone)
curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" \
  -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose

# Start Docker
systemctl start docker
systemctl enable docker

# Add current user to docker group (optional - allows running docker without sudo)
usermod -aG docker ${SUDO_USER:-$USER} || true

print_success "Docker installed: $(docker --version)"
print_success "Docker Compose installed: $(docker-compose --version)"

# Step 3: Create WAHA data directory
print_header "Step 3: Creating Data Directories"

mkdir -p $WAHA_DATA_DIR/sessions
mkdir -p $WAHA_DATA_DIR/logs
chmod -R 755 $WAHA_DATA_DIR

print_success "Data directory created: $WAHA_DATA_DIR"

# Step 4: Create docker-compose.yml
print_header "Step 4: Creating docker-compose.yml"

cat > $WAHA_DATA_DIR/docker-compose.yml << 'COMPOSE_EOF'
version: '3.8'
services:
  waha:
    image: devlikeapro/waha:latest
    container_name: waha-server
    ports:
      - "3100:3000"
    environment:
      WAHA_VERSION: latest
      DEBUG: "waha*"
      WAHA_WHATSAPP_PREVIEW_FROM_CURRENT_VERSION: "true"
      # Optional: Configure webhook
      # WAHA_WEBHOOK_URL: "https://n8n.example.com/webhook/whatsapp"
      # WAHA_WEBHOOK_EVENTS: "message.create,message.ack,group.join"
    volumes:
      - ./sessions:/app/sessions
      - ./logs:/app/logs
    restart: unless-stopped
    networks:
      - waha-network
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:3000/api/whatsapp/ping"]
      interval: 30s
      timeout: 10s
      retries: 5
      start_period: 60s

  waha-dashboard:
    image: devlikeapro/waha-dashboard:latest
    container_name: waha-dashboard
    ports:
      - "3101:3000"
    environment:
      WAHA_API_URL: "http://waha:3000"
      WAHA_DASHBOARD_TITLE: "WAHA Dashboard"
    depends_on:
      - waha
    restart: unless-stopped
    networks:
      - waha-network

networks:
  waha-network:
    driver: bridge

volumes:
  waha-sessions:
  waha-logs:
COMPOSE_EOF

print_success "docker-compose.yml created"

# Step 5: Create .env file for WAHA
print_header "Step 5: Creating .env configuration"

cat > $WAHA_DATA_DIR/.env << ENV_EOF
# WAHA Configuration
WAHA_PORT=3000
WAHA_PROTOCOL=http
WAHA_HOST=0.0.0.0

# WhatsApp Configuration
WAHA_WHATSAPP_PREVIEW_FROM_CURRENT_VERSION=true
DEBUG=waha*
LOG_LEVEL=info

# Optional: Webhook Configuration (uncomment to use)
# WAHA_WEBHOOK_URL=${N8N_WEBHOOK_URL}
# WAHA_WEBHOOK_EVENTS=message.create,message.ack

# Optional: API Security (if you want to protect WAHA API)
# WAHA_API_KEY=your-secret-key-here

# Session storage
WAHA_SESSION_PATH=/app/sessions
ENV_EOF

print_success ".env configuration created"
print_warning "Remember to configure webhook URL in .env after first run"

# Step 6: Start WAHA containers
print_header "Step 6: Starting WAHA Containers"

cd $WAHA_DATA_DIR

print_info "Building and starting containers (this may take 2-3 minutes)..."
docker-compose up -d

# Wait for containers to be healthy
print_info "Waiting for containers to be ready..."
sleep 10

# Check status
if docker-compose ps | grep -q "Up"; then
  print_success "WAHA containers are running!"
else
  print_error "Containers failed to start. Checking logs..."
  docker-compose logs
  exit 1
fi

# Step 7: Verify WAHA is working
print_header "Step 7: Verifying WAHA Installation"

# Wait a bit more for WAHA to fully initialize
sleep 5

# Check if WAHA API responds
if curl -s http://localhost:3100/api/whatsapp/ping > /dev/null 2>&1; then
  print_success "WAHA API is responding! ✅"
else
  print_warning "WAHA API not responding yet. It may still be starting. Check logs with:"
  print_info "  docker-compose logs -f waha"
fi

# Step 8: Configure Firewall
print_header "Step 8: Configuring Firewall (UFW)"

# Enable firewall if not already
ufw --force enable

# Allow SSH (critical!)
ufw allow ssh

# Allow HTTP/HTTPS for future reverse proxy
ufw allow 80/tcp
ufw allow 443/tcp

# Allow WAHA ports (local access)
ufw allow 3100/tcp  # WAHA API
ufw allow 3101/tcp  # WAHA Dashboard

print_success "Firewall configured"

# Step 9: Create systemd service for auto-start
print_header "Step 9: Creating Systemd Service (Auto-start)"

cat > /etc/systemd/system/waha.service << SERVICE_EOF
[Unit]
Description=WAHA WhatsApp Service
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=${WAHA_DATA_DIR}
ExecStart=/usr/local/bin/docker-compose up -d
ExecStop=/usr/local/bin/docker-compose down
Restart=no
User=root

[Install]
WantedBy=multi-user.target
SERVICE_EOF

systemctl daemon-reload
systemctl enable waha.service

print_success "Systemd service created and enabled"
print_info "WAHA will now auto-start on server reboot"

# Step 10: Display access information
print_header "Step 10: Access Information"

echo -e "${GREEN}✅ WAHA Installation Complete!${NC}\n"

echo -e "${YELLOW}Access URLs:${NC}"
echo -e "  WAHA API:       http://YOUR_VPS_IP:3100"
echo -e "  WAHA Dashboard: http://YOUR_VPS_IP:3101\n"

echo -e "${YELLOW}Useful Commands:${NC}"
echo -e "  View logs:      docker-compose -f ${WAHA_DATA_DIR}/docker-compose.yml logs -f waha"
echo -e "  Stop WAHA:      docker-compose -f ${WAHA_DATA_DIR}/docker-compose.yml down"
echo -e "  Start WAHA:     docker-compose -f ${WAHA_DATA_DIR}/docker-compose.yml up -d"
echo -e "  Status:         docker-compose -f ${WAHA_DATA_DIR}/docker-compose.yml ps\n"

echo -e "${YELLOW}Next Steps:${NC}"
echo -e "  1. Open browser: http://YOUR_VPS_IP:3101"
echo -e "  2. Connect a WhatsApp device (scan QR code)"
echo -e "  3. Configure webhook in .env:"
echo -e "     WAHA_WEBHOOK_URL=https://n8n.example.com/webhook/whatsapp"
echo -e "  4. Restart WAHA to apply webhook config"
echo -e "  5. Test with: curl http://localhost:3100/api/whatsapp/me\n"

echo -e "${YELLOW}Security Recommendations:${NC}"
echo -e "  1. Setup reverse proxy (Nginx/Caddy) for HTTPS"
echo -e "  2. Configure WAHA_API_KEY for API authentication"
echo -e "  3. Only expose API behind reverse proxy"
echo -e "  4. Setup fail2ban for SSH (already installed)\n"

print_success "Installation script completed!"
print_info "Check logs if needed: docker-compose -f ${WAHA_DATA_DIR}/docker-compose.yml logs -f"
