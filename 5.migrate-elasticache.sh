#!/bin/bash
set -euo pipefail
source ./shared.sh

CLUSTER_ID="myredis"
SNAP_NAME="${CLUSTER_ID}-snapshot-$TIMESTAMP"

if exists_resource "elasticache describe-snapshots" "$SNAP_NAME" "$SRC_PROFILE"; then
  log "Snapshot $SNAP_NAME already exists. Skipping."
else
  log "Creating Redis snapshot..."
  aws --profile "$SRC_PROFILE" --region "$REGION" elasticache create-snapshot \
      --replication-group-id "$CLUSTER_ID" --snapshot-name "$SNAP_NAME"
  aws --profile "$SRC_PROFILE" --region "$REGION" elasticache wait snapshot-available \
      --snapshot-name "$SNAP_NAME"
fi

# Share snapshot
DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)
aws --profile "$SRC_PROFILE" --region "$REGION" elasticache modify-snapshot-attribute \
    --snapshot-name "$SNAP_NAME" \
    --attribute-name restore \
    --operation-type add \
    --user-ids-to-add "$DEST_ACCOUNT_ID"

# Restore in destination
if exists_resource "elasticache describe-replication-groups" "$CLUSTER_ID" "$DEST_PROFILE"; then
  log "ElastiCache cluster $CLUSTER_ID already exists in destination."
else
  log "Restoring ElastiCache from snapshot..."
  aws --profile "$DEST_PROFILE" --region "$REGION" elasticache create-replication-group \
      --replication-group-id "$CLUSTER_ID" \
      --replication-group-description "Restored Redis" \
      --snapshot-name "$SNAP_NAME" \
      --cache-node-type cache.t3.micro \
      --engine redis \
      --num-node-groups 1 --replicas-per-node-group 0
fi
