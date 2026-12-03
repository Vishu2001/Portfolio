#!/bin/bash
# Runs ON the EC2 instance (as root, via "aws ssm send-command"). One deploy =
#   1) download this commit's compose file + nginx config from GitHub
#   2) build /opt/portfolio/.env from SSM Parameter Store (secrets never touch git or CI logs)
#   3) log in to ECR, pull the images for the given tags, (re)start what changed
#
# Usage: deploy.sh <git-sha> [api-tag] [web-tag]
#   Tags default to the ones currently deployed (kept in /opt/portfolio/tags), so a backend-only
#   deploy doesn't touch the frontend and vice versa.
set -euo pipefail

SHA="$1"
APP_DIR=/opt/portfolio
REGION=ap-southeast-2
PARAM_PATH=/portfolio/prod
RAW="https://raw.githubusercontent.com/Vishu2001/Portfolio/${SHA}/deploy"
cd "$APP_DIR"

# Backend and frontend pipelines may deploy at the same moment: take turns (wait up to 10 min)
exec 9> "$APP_DIR/.deploy.lock"
flock -w 600 9 || { echo "Another deploy is still running"; exit 1; }

# ---- image tags: new ones from the arguments, otherwise keep the deployed ones
touch tags
API_TAG="${2:-$(grep -oP '^API_TAG=\K.*' tags || true)}"
WEB_TAG="${3:-$(grep -oP '^WEB_TAG=\K.*' tags || true)}"
[ -n "$API_TAG" ] && [ -n "$WEB_TAG" ] || { echo "Need both image tags on the first deploy"; exit 1; }
printf 'API_TAG=%s\nWEB_TAG=%s\n' "$API_TAG" "$WEB_TAG" > tags

# ---- 1) config files for exactly this commit
curl -fsSL "$RAW/docker-compose.prod.yml" -o docker-compose.yml
curl -fsSL "$RAW/nginx.conf" -o nginx.conf

# ---- 2) .env from Parameter Store (owner-only file permissions)
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
umask 077
{
  echo "REGISTRY=${REGISTRY}"
  cat tags
  # Each parameter /portfolio/prod/NAME becomes a line NAME=value
  aws ssm get-parameters-by-path --region "$REGION" --path "$PARAM_PATH" --with-decryption \
    --query "Parameters[].[Name,Value]" --output text |
    while IFS=$'\t' read -r name value; do echo "${name##*/}=${value}"; done
} > .env.new
mv .env.new .env

# ---- 3) pull + start
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"
PROFILE_ARGS=()
grep -q '^APP_KAFKA_ENABLED=true$' .env && PROFILE_ARGS=(--profile kafka)
docker compose "${PROFILE_ARGS[@]}" pull --quiet
# Only containers whose image or config changed are recreated; the rest keep running
docker compose "${PROFILE_ARGS[@]}" up -d --remove-orphans
docker image prune -f > /dev/null    # free disk: drop images no container uses anymore

# ---- wait until the backend reports healthy (Docker HEALTHCHECK from backend/Dockerfile)
for i in $(seq 1 60); do
  status=$(docker inspect --format '{{.State.Health.Status}}' portfolio-backend 2>/dev/null || echo starting)
  [ "$status" = healthy ] && { echo "Deployed ${SHA}: api=${API_TAG} web=${WEB_TAG}"; docker compose ps; exit 0; }
  sleep 5
done
echo "Backend did not become healthy in 5 minutes"; docker compose logs --tail 80 backend; exit 1
