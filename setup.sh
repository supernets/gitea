#!/bin/bash
# SuperNETs Gitea Deployment - Developed by acidvegas (https://git.supernets.org/supernets/gitea)
# gitea/setup.sh

# Load environment variables
[ -f .env ] && source .env || { echo "Error: .env file not found"; exit 1; }

# Exit on error & verbose mode (no xtrace, it would print the secrets)
set -ev

# Remove existing docker container if it exists
docker rm -f gitea 2>/dev/null || true

# Generate secret key using the Gitea binary itself
if [ -z "${GITEA_SECRET_KEY}" ]; then
  GITEA_SECRET_KEY=$(docker run --rm gitea/gitea:latest-rootless gitea generate secret SECRET_KEY)
  if grep -q "GITEA_SECRET_KEY" .env; then
    sed -i "s|GITEA_SECRET_KEY=.*|GITEA_SECRET_KEY=${GITEA_SECRET_KEY}|g" .env
  else
    echo "GITEA_SECRET_KEY=${GITEA_SECRET_KEY}" >> .env
  fi
fi

# Generate internal token using the Gitea binary itself
if [ -z "${GITEA_INTERNAL_TOKEN}" ]; then
  GITEA_INTERNAL_TOKEN=$(docker run --rm gitea/gitea:latest-rootless gitea generate secret INTERNAL_TOKEN)
  if grep -q "GITEA_INTERNAL_TOKEN" .env; then
    sed -i "s|GITEA_INTERNAL_TOKEN=.*|GITEA_INTERNAL_TOKEN=${GITEA_INTERNAL_TOKEN}|g" .env
  else
    echo "GITEA_INTERNAL_TOKEN=${GITEA_INTERNAL_TOKEN}" >> .env
  fi
fi

# Generate the OAuth2 JWT secret, Gitea refuses to start without one and can't save its own in the read-only conf dir
if [ -z "${GITEA_OAUTH2_JWT_SECRET}" ]; then
  GITEA_OAUTH2_JWT_SECRET=$(docker run --rm gitea/gitea:latest-rootless gitea generate secret JWT_SECRET)
  if grep -q "GITEA_OAUTH2_JWT_SECRET" .env; then
    sed -i "s|GITEA_OAUTH2_JWT_SECRET=.*|GITEA_OAUTH2_JWT_SECRET=${GITEA_OAUTH2_JWT_SECRET}|g" .env
  else
    echo "GITEA_OAUTH2_JWT_SECRET=${GITEA_OAUTH2_JWT_SECRET}" >> .env
  fi
fi

# Create directories for Gitea data
mkdir -p /opt/container-storage/gitea/data/gitea/conf /opt/container-storage/gitea/data/gitea/custom

# Copy custom templates and assets into GITEA_CUSTOM (/var/lib/gitea/custom)
cp -r custom/* /opt/container-storage/gitea/data/gitea/custom/

# Copy app.ini to where Gitea actually reads it and fill in secrets
cp app.ini /opt/container-storage/gitea/data/gitea/conf/app.ini
sed -i "s|__SECRET_KEY__|${GITEA_SECRET_KEY}|g"         /opt/container-storage/gitea/data/gitea/conf/app.ini
sed -i "s|__INTERNAL_TOKEN__|${GITEA_INTERNAL_TOKEN}|g" /opt/container-storage/gitea/data/gitea/conf/app.ini
sed -i "s|__OAUTH2_JWT_SECRET__|${GITEA_OAUTH2_JWT_SECRET}|g" /opt/container-storage/gitea/data/gitea/conf/app.ini
sed -i "s|__WEBHOOK_ALLOWED_HOST__|${GITEA_WEBHOOK_ALLOWED_HOST}|g" /opt/container-storage/gitea/data/gitea/conf/app.ini

# Run the rootless Gitea container (USER=git satisfies RUN_USER since our UID has no passwd entry in the image)
docker run -d --restart unless-stopped --name gitea --user $(id -u):$(id -g) -e USER=git --cap-drop ALL --security-opt no-new-privileges --pids-limit 1024 --memory 4g -p 127.0.0.1:3000:3000 -p 2222:2222 -v /opt/container-storage/gitea/data/gitea:/var/lib/gitea -v /opt/container-storage/gitea/data/gitea/conf:/etc/gitea:ro gitea/gitea:latest-rootless

# Wait for Gitea to be ready, then create the admin user with a random password if it does not exist
sleep 5
if ! docker exec gitea gitea admin user list --admin | grep -qw acidvegas; then
  ADMIN_PASSWORD=$(openssl rand -base64 12)
  docker exec gitea gitea admin user create --admin --username acidvegas --password ${ADMIN_PASSWORD} --email acid.vegas@acid.vegas
  echo "Admin password: ${ADMIN_PASSWORD}"
fi