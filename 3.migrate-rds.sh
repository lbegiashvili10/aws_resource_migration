#!/bin/bash
set -euo pipefail
source ./shared.sh

RDS_ID="mydb"
SNAP_NAME="${RDS_ID}-snapshot-$TIMESTAMP"

log "Checking if snapshot already exists..."
if exists_resource "rds describe-db-snapshots --snapshot-type manual" "$SNAP_NAME" "$SRC_PROFILE"; then
  log "Snapshot $SNAP_NAME already exists. Skipping snapshot creation."
else
  log "Creating RDS snapshot..."
  aws --profile "$SRC_PROFILE" --region "$REGION" rds create-db-snapshot \
      --db-instance-identifier "$RDS_ID" --db-snapshot-identifier "$SNAP_NAME"
  aws --profile "$SRC_PROFILE" --region "$REGION" rds wait db-snapshot-available \
      --db-snapshot-identifier "$SNAP_NAME"
fi

# Share snapshot
DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)
aws --profile "$SRC_PROFILE" --region "$REGION" rds modify-db-snapshot-attribute \
    --db-snapshot-identifier "$SNAP_NAME" \
    --attribute-name restore \
    --values-to-add "$DEST_ACCOUNT_ID"

# Restore snapshot in destination
if exists_resource "rds describe-db-instances" "$RDS_ID" "$DEST_PROFILE"; then
  log "RDS $RDS_ID already exists in destination. Skipping restore."
else
  log "Restoring RDS from shared snapshot..."
  aws --profile "$DEST_PROFILE" --region "$REGION" rds restore-db-instance-from-db-snapshot \
      --db-instance-identifier "$RDS_ID" \
      --db-snapshot-identifier "$SNAP_NAME" \
      --db-instance-class db.t3.medium \
      --db-subnet-group-name "default" \
      --publicly-accessible
  aws --profile "$DEST_PROFILE" --region "$REGION" rds wait db-instance-available \
      --db-instance-identifier "$RDS_ID"
fi
