#!/bin/bash
set -euo pipefail
source ./shared.sh

# Get KMS keys
log "Fetching KMS keys..."
KEY_IDS=$(aws --profile "$SRC_PROFILE" --region "$REGION" kms list-keys --query 'Keys[].KeyId' --output text)
DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)

for KEY_ID in $KEY_IDS; do
  log "Processing KMS key $KEY_ID..."

  # The output of get-key-policy has the policy as a JSON string inside a JSON object.
  # We need to extract it, parse it, modify it, and then use it.
  POLICY_JSON=$(aws --profile "$SRC_PROFILE" --region "$REGION" kms get-key-policy \
    --key-id "$KEY_ID" --policy-name default --output json)

  # Extract the policy string
  POLICY_DOC=$(echo "$POLICY_JSON" | jq -r '.Policy')

  # Add destination account to key policy if not present
  if ! echo "$POLICY_DOC" | grep -q "$DEST_ACCOUNT_ID"; then
    log "Updating KMS key policy for $KEY_ID to include account $DEST_ACCOUNT_ID"
    
    # This jq filter handles cases where Principal.AWS is a string or an array
    MODIFIED_POLICY_DOC=$(echo "$POLICY_DOC" | jq ".Statement[0].Principal.AWS |= if type == \"string\" then [.] else . end | .Statement[0].Principal.AWS += [\"arn:aws:iam::$DEST_ACCOUNT_ID:root\"]")

    aws --profile "$SRC_PROFILE" --region "$REGION" kms put-key-policy \
      --key-id "$KEY_ID" --policy-name default --policy "$MODIFIED_POLICY_DOC"
  else
    log "KMS key $KEY_ID already shared with account $DEST_ACCOUNT_ID."
  fi
done
