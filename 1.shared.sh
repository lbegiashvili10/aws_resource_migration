#!/bin/bash
set -euo pipefail

# ─────────────────────────────────────────────
#  CONFIGURATION
# ─────────────────────────────────────────────
REGION="eu-central-1"         # Change region if needed
SRC_PROFILE="src"             # Source account CLI profile
DEST_PROFILE="dest"           # Destination account CLI profile
TIMESTAMP=$(date +%Y%m%d-%H%M)
LOG_DIR="./logs"
mkdir -p "$LOG_DIR"

# ─────────────────────────────────────────────
#  FUNCTIONS
# ─────────────────────────────────────────────
log() { echo "[$(date '+%H:%M:%S')] $1"; }

exists_resource() {
  local cmd="$1"
  local name="$2"
  local profile="$3"
  aws --profile "$profile" --region "$REGION" $cmd 2>/dev/null | grep -q "$name" || return 1
}

create_profile_if_needed() {
  local profile_name=$1

  if aws configure list-profiles | grep -q "^${profile_name}$"; then
    log " AWS CLI profile '$profile_name' already exists."
  else
    log " Creating AWS CLI profile '$profile_name'..."
    read -rp "Enter AWS Access Key ID for profile '$profile_name': " AWS_ACCESS_KEY_ID
    read -rsp "Enter AWS Secret Access Key for profile '$profile_name': " AWS_SECRET_ACCESS_KEY
    echo
    read -rp "Enter default region for '$profile_name' [${REGION}]: " INPUT_REGION
    REGION_SELECTED=${INPUT_REGION:-$REGION}

    aws configure set aws_access_key_id "$AWS_ACCESS_KEY_ID" --profile "$profile_name"
    aws configure set aws_secret_access_key "$AWS_SECRET_ACCESS_KEY" --profile "$profile_name"
    aws configure set region "$REGION_SELECTED" --profile "$profile_name"
    aws configure set output json --profile "$profile_name"

    log " Profile '$profile_name' created."
  fi
}

verify_profile() {
  local profile_name=$1
  log " Verifying profile '$profile_name' access..."
  if ! aws --profile "$profile_name" sts get-caller-identity --output text &>/dev/null; then
    log " Unable to authenticate profile '$profile_name'. Please re-enter credentials."
    aws configure --profile "$profile_name"
  else
    local account_id
    account_id=$(aws --profile "$profile_name" sts get-caller-identity --query Account --output text)
    log " Verified '$profile_name' (Account ID: $account_id)"
  fi
}

create_s3_bucket_with_policy() {
  local bucket_name=$1
  local owner_profile=$2
  local partner_account=$3

  if aws --profile "$owner_profile" s3api head-bucket --bucket "$bucket_name" 2>/dev/null; then
    log " S3 bucket '$bucket_name' already exists."
  else
    log " Creating S3 bucket '$bucket_name'..."
    aws --profile "$owner_profile" --region "$REGION" s3api create-bucket \
      --bucket "$bucket_name" \
      --create-bucket-configuration LocationConstraint="$REGION" \
      >/dev/null

    log " Applying cross-account policy for account $partner_account..."
    POLICY=$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "CrossAccountAccess",
      "Effect": "Allow",
      "Principal": { "AWS": "arn:aws:iam::${partner_account}:root" },
      "Action": [
        "s3:GetObject",
        "s3:PutObject",
        "s3:ListBucket"
      ],
      "Resource": [
        "arn:aws:s3:::${bucket_name}",
        "arn:aws:s3:::${bucket_name}/*"
      ]
    }
  ]
}
EOF
)
    aws --profile "$owner_profile" s3api put-bucket-policy \
      --bucket "$bucket_name" \
      --policy "$POLICY"

    log " S3 bucket '$bucket_name' created and shared with $partner_account."
  fi
}

# ─────────────────────────────────────────────
#  MAIN SETUP
# ─────────────────────────────────────────────
log " Checking AWS profiles..."
create_profile_if_needed "$SRC_PROFILE"
create_profile_if_needed "$DEST_PROFILE"

verify_profile "$SRC_PROFILE"
verify_profile "$DEST_PROFILE"

SRC_ACCOUNT_ID=$(aws --profile "$SRC_PROFILE" sts get-caller-identity --query Account --output text)
DEST_ACCOUNT_ID=$(aws --profile "$DEST_PROFILE" sts get-caller-identity --query Account --output text)

log "Source Account ID: $SRC_ACCOUNT_ID"
log "Destination Account ID: $DEST_ACCOUNT_ID"

# Bucket names (globally unique, safe format)
S3_BUCKET_SRC="migration-${SRC_ACCOUNT_ID}-${REGION}"
S3_BUCKET_DEST="migration-${DEST_ACCOUNT_ID}-${REGION}"

# ─────────────────────────────────────────────
#  CREATE BUCKETS WITH CROSS-ACCOUNT POLICIES
# ─────────────────────────────────────────────
create_s3_bucket_with_policy "$S3_BUCKET_SRC" "$SRC_PROFILE" "$DEST_ACCOUNT_ID"
create_s3_bucket_with_policy "$S3_BUCKET_DEST" "$DEST_PROFILE" "$SRC_ACCOUNT_ID"

# ─────────────────────────────────────────────
#  EXPORT ENVIRONMENT
# ─────────────────────────────────────────────
export REGION SRC_PROFILE DEST_PROFILE SRC_ACCOUNT_ID DEST_ACCOUNT_ID LOG_DIR TIMESTAMP S3_BUCKET_SRC S3_BUCKET_DEST

log " Environment initialized successfully."
log "  S3 Source bucket: $S3_BUCKET_SRC"
log "  S3 Destination bucket: $S3_BUCKET_DEST"
