#!/bin/bash
# SuperNETs Gitea Deployment - Developed by acidvegas (https://git.supernets.org/supernets/gitea)
# gitea/update.sh

# Pull the latest image and redeploy with setup.sh if it changed. If the new version doesn't come up healthy, the old
# image and the database from before the switch are put back and this exits 1, so the unit shows as failed.

set -u
cd "$(dirname "$(realpath "$0")")"

IMAGE=gitea/gitea:latest-rootless
DB=${GITEA_DB:-/opt/container-storage/gitea/data/gitea/data/gitea.db}
BACKUPS=${GITEA_DB_BACKUPS:-/opt/container-storage/gitea/db-before-update}
TRIES=${GITEA_HEALTH_TRIES:-90} # health checks, 2 seconds apart

healthy() {
	for _ in $(seq "$TRIES"); do
		[ "$(curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/api/healthz)" = 200 ] && return 0
		sleep 2
	done
	return 1
}

OLD=$(docker inspect -f '{{.Image}}' gitea) || { echo 'No gitea container, run setup.sh first'; exit 1; }
docker pull -q $IMAGE || exit 1
NEW=$(docker image inspect -f '{{.Id}}' $IMAGE)

if [ "$OLD" = "$NEW" ]; then
	echo 'Gitea is already on the latest image'
	exit 0
fi

mkdir -p "$BACKUPS" || exit 1
COPY="$BACKUPS/$(date +%Y%m%d-%H%M%S).db"

docker stop gitea >/dev/null || exit 1
if ! { cp -p "$DB" "$COPY" && { [ ! -e "$DB-wal" ] || cp -p "$DB-wal" "$COPY-wal"; }; }; then
	echo 'Could not copy the database, nothing was updated'
	docker start gitea
	exit 1
fi

# The health check decides, setup.sh can fail on its admin check while a slow migration is still running
./setup.sh >/dev/null 2>&1 || echo 'setup.sh returned an error, checking whether Gitea is up anyway'

if healthy; then
	echo "Updated to $(docker exec gitea gitea --version)"
	docker image rm "$OLD" >/dev/null 2>&1
	ls -1t "$BACKUPS"/*.db | tail -n +4 | while read -r old; do rm -f "$old" "$old-wal"; done # Keep the last 3
	exit 0
fi

echo 'The new version did not come up, putting the old one back. Its last log lines:'
docker logs --tail 20 gitea 2>&1
docker rm -f gitea >/dev/null 2>&1
docker tag "$OLD" $IMAGE
rm -f "$DB-wal" "$DB-shm"
cp -p "$COPY" "$DB"
[ ! -e "$COPY-wal" ] || cp -p "$COPY-wal" "$DB-wal"
./setup.sh >/dev/null 2>&1

healthy && echo 'The old version is back up' || echo 'The old version did not come up either, Gitea is down'
exit 1
