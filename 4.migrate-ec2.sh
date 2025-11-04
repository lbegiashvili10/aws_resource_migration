#!/bin/bash
set -euo pipefail
source ./shared.sh

INSTANCE_ID="i-xxxxxxxxxxxx"
AMI_NAME="migration-ami-$INSTANCE_ID-$TIMESTAMP"

if exists_resource "ec2 describe-images --owners self" "$AMI_NAME" "$SRC_PROFILE"; then
  log "AMI already exists. Skipping creation."
else
  log "Creating AMI..."
  AMI_ID=$(aws --profile "$SRC_PROFILE" --region "$REGION" ec2 create-image \
      --instance-id "$INSTANCE_ID" --name "$AMI_NAME" --no-reboot \
      --query 'ImageId' --output text)
  aws --profile "$SRC_PROFILE" --region "$REGION" ec2 wait image-available --image-ids "$AMI_ID"
fi

# Share AMI
DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)
aws --profile "$SRC_PROFILE" --region "$REGION" ec2 modify-image-attribute \
    --image-id "$AMI_ID" \
    --launch-permission "Add=[{UserId=$DEST_ACCOUNT_ID}]"

# Copy AMI
if exists_resource "ec2 describe-images --owners self" "$AMI_NAME" "$DEST_PROFILE"; then
  log "AMI already copied to destination."
else
  log "Copying AMI to destination..."
  NEW_AMI=$(aws --profile "$DEST_PROFILE" --region "$REGION" ec2 copy-image \
      --source-image-id "$AMI_ID" --source-region "$REGION" --name "$AMI_NAME" \
      --query 'ImageId' --output text)
  aws --profile "$DEST_PROFILE" --region "$REGION" ec2 wait image-available --image-ids "$NEW_AMI"

  log "Launching instance from AMI..."
  aws --profile "$DEST_PROFILE" --region "$REGION" ec2 run-instances \
      --image-id "$NEW_AMI" --instance-type t3.medium --count 1
fi
