#!/bin/bash

# Coffi Status Update Script
# Usage: ./update-status.sh [prod|dev] [options]

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Only the fields given on the command line change. Every other key in the
# status file (feature switches such as marketplaceEnabled, paywallEnabled,
# coffeeSubscriptionEnabled, ...) is kept exactly as it is: see
# scripts/set_status.py, which does the write and refuses to drop or alter
# anything it was not asked to change.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SET_STATUS="$SCRIPT_DIR/scripts/set_status.py"

# Default values
ENVIRONMENT=""
SET_ARGS=()
MAINTENANCE=""
MESSAGE=""
VERSION=""
UPDATE_MESSAGE=""
UPDATE_MESSAGE_GIVEN=false
NO_COMMIT=false

# Function to display usage
usage() {
    echo "Usage: $0 [prod|dev] [options]"
    echo ""
    echo "Options:"
    echo "  --maintenance [true|false]  Set maintenance mode"
    echo "  --message \"text\"            Set maintenance message (use \"\" for null)"
    echo "  --version \"x.y.z\"           Set minimum version"
    echo "  --update-message \"text\"     Set update message (use \"\" for null)"
    echo "  --no-commit                 Write the file only; do not offer to commit and push"
    echo "  --help                      Show this help message"
    echo ""
    echo "Fields you do not pass are left as they are; all other keys are kept."
    echo ""
    echo "Examples:"
    echo "  $0 prod --maintenance true --message \"Scheduled maintenance\""
    echo "  $0 dev --maintenance false"
    echo "  $0 prod --version \"2.0.0\" --update-message \"Critical update required\""
    exit 1
}

# Parse command line arguments
if [ $# -eq 0 ]; then
    usage
fi

ENVIRONMENT=$1
shift

if [ "$ENVIRONMENT" != "prod" ] && [ "$ENVIRONMENT" != "dev" ]; then
    echo -e "${RED}Error: First argument must be 'prod' or 'dev'${NC}"
    usage
fi

# Parse options
while [[ $# -gt 0 ]]; do
    case $1 in
        --maintenance)
            MAINTENANCE="${2-}"
            if [ "$MAINTENANCE" != "true" ] && [ "$MAINTENANCE" != "false" ]; then
                echo -e "${RED}Error: --maintenance must be 'true' or 'false'${NC}"
                exit 1
            fi
            SET_ARGS+=(--maintenance "$MAINTENANCE")
            shift 2
            ;;
        --message)
            [ $# -ge 2 ] || { echo -e "${RED}Error: --message needs a value${NC}"; exit 1; }
            MESSAGE="$2"
            SET_ARGS+=(--message "$MESSAGE")
            shift 2
            ;;
        --version)
            VERSION="${2-}"
            if [ -z "$VERSION" ]; then
                echo -e "${RED}Error: --version needs a value${NC}"
                exit 1
            fi
            SET_ARGS+=(--minimum-version "$VERSION")
            shift 2
            ;;
        --update-message)
            [ $# -ge 2 ] || { echo -e "${RED}Error: --update-message needs a value${NC}"; exit 1; }
            UPDATE_MESSAGE="$2"
            UPDATE_MESSAGE_GIVEN=true
            SET_ARGS+=(--update-message "$UPDATE_MESSAGE")
            shift 2
            ;;
        --no-commit)
            NO_COMMIT=true
            shift
            ;;
        --help)
            usage
            ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}"
            usage
            ;;
    esac
done

# Determine which file to update
if [ "$ENVIRONMENT" = "prod" ]; then
    STATUS_FILE="status.json"
else
    STATUS_FILE="dev-status.json"
fi

# Read current status
if [ ! -f "$STATUS_FILE" ]; then
    echo -e "${RED}Error: $STATUS_FILE not found${NC}"
    exit 1
fi

if [ ! -f "$SET_STATUS" ]; then
    echo -e "${RED}Error: $SET_STATUS not found${NC}"
    exit 1
fi

CURRENT_VERSION=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['minimumVersion'])" "$STATUS_FILE")

# Change only the given fields (and `updated`). set_status.py checks the
# result and leaves the file untouched if anything would be lost.
if ! NEW_JSON=$(python3 "$SET_STATUS" "$STATUS_FILE" ${SET_ARGS[@]+"${SET_ARGS[@]}"}); then
    echo -e "${RED}Error: $STATUS_FILE was not changed${NC}"
    exit 1
fi

# Read back what was written, for the summary and the commit message
read_field() {
    python3 -c "import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print(json.dumps(v) if not isinstance(v, str) else v)" "$STATUS_FILE" "$1"
}
MAINTENANCE=$(read_field maintenance)
MESSAGE=$(read_field message)
VERSION=$(read_field minimumVersion)
UPDATE_MESSAGE=$(read_field updateMessage)
TIMESTAMP=$(read_field updated)

# Display the update
echo -e "${GREEN}✓ Updated $STATUS_FILE${NC}"
echo ""
echo "New status:"
echo -e "${YELLOW}Environment:${NC} $ENVIRONMENT"
echo -e "${YELLOW}Maintenance:${NC} $MAINTENANCE"
echo -e "${YELLOW}Message:${NC} $MESSAGE"
echo -e "${YELLOW}Min Version:${NC} $VERSION"
echo -e "${YELLOW}Update Message:${NC} $UPDATE_MESSAGE"
echo -e "${YELLOW}Updated:${NC} $TIMESTAMP"
echo ""
echo "Full file:"
echo "$NEW_JSON"
echo ""

if [ "$NO_COMMIT" = true ]; then
    echo -e "${YELLOW}Changes saved locally (--no-commit)${NC}"
    exit 0
fi

# Ask if user wants to commit and push
read -p "Do you want to commit and push these changes? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    # Build a descriptive commit message
    COMMIT_MSG="Update $ENVIRONMENT status:"
    
    if [ "$MAINTENANCE" = "true" ]; then
        COMMIT_MSG="$COMMIT_MSG Enable maintenance"
        if [ "$MESSAGE" != "null" ]; then
            COMMIT_MSG="$COMMIT_MSG - $MESSAGE"
        fi
    elif [ "$VERSION" != "$CURRENT_VERSION" ] || [ "$UPDATE_MESSAGE_GIVEN" = true ]; then
        COMMIT_MSG="$COMMIT_MSG Update minimum version to $VERSION"
        if [ "$UPDATE_MESSAGE" != "null" ]; then
            COMMIT_MSG="$COMMIT_MSG - $UPDATE_MESSAGE"
        fi
    else
        COMMIT_MSG="$COMMIT_MSG Normal operation"
    fi
    
    git add "$STATUS_FILE"
    git commit -m "$COMMIT_MSG"
    git push
    echo -e "${GREEN}✓ Changes pushed to GitHub${NC}"
    echo ""
    echo "Status will be available at:"
    if [ "$ENVIRONMENT" = "prod" ]; then
        echo "https://coffi-app.github.io/coffi-status/status.json"
    else
        echo "https://coffi-app.github.io/coffi-status/dev-status.json"
    fi
else
    echo -e "${YELLOW}Changes saved locally but not pushed${NC}"
fi