#!/bin/bash
set -euo pipefail
source ./shared.sh

# Get KMS keys used by RDS and EC2
log "Fetching KMS keys..."
KEY_IDS=$(aws --profile "$SRC_PROFILE" --region "$REGION" kms list-keys --query 'Keys[].KeyId' --output text)

for KEY_ID in $KEY_IDS; do
  POLICY_FILE="kms-policy-$KEY_ID.json"
  aws --profile "$SRC_PROFILE" --region "$REGION" kms get-key-policy \
      --key-id "$KEY_ID" --policy-name default > "$POLICY_FILE"

  # Add destination account to key policy if not present
  DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)
  if ! grep -q "$DEST_ACCOUNT_ID" "$POLICY_FILE"; then
    log "Updating KMS key policy for $KEY_ID to include account $DEST_ACCOUNT_ID"
    TMP_POLICY=$(mktemp)
    jq ".Statement[0].Principal.AWS |= if type==\"string\" then [.] else . end | .Statement[0].Principal.AWS += [\"arn:aws:iam::$DEST_ACCOUNT_ID:root\"]" "$POLICY_FILE" > "$TMP_POLICY"
    aws --profile "$SRC_PROFILE" --region "$REGION" kms put-key-policy \
        --key-id "$KEY_ID" --policy-name default --policy file://"$TMP_POLICY"
  else
    log "KMS key $KEY_ID already shared with destination."
  fi
done
