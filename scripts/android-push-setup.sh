#!/usr/bin/env bash
# Turns on Android push notifications for Baget. Run it in Google Cloud Shell (shell.cloud.google.com):
#   bash <(curl -s https://raw.githubusercontent.com/Lwhite15/Baget-12/main/scripts/android-push-setup.sh)
#
# What it does, all in Google Cloud project rising-ethos-515002-f7 ("My Project 48119"):
#   1. Adds Firebase to the project and registers the Android app app.baget (the app's push config).
#   2. Allows service-account keys in this one project only (the org blocks them by default; the rest of the
#      org stays locked down).
#   3. Creates the server's account baget-server, allowed to send pushes, with one key.
#   4. Saves the key and the push config as GitHub secrets (you sign in to GitHub once), then deletes both files.
# Safe to run again: each step skips what already exists.
set -uo pipefail

P=rising-ethos-515002-f7
PN=657519393653
SA=baget-server@$P.iam.gserviceaccount.com
REPO=Lwhite15/Baget-12
FB=https://firebase.googleapis.com/v1beta1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

say() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31mSTOPPED: %s\033[0m\nSend Claude a screenshot of this.\n' "$*"; exit 1; }
api() { curl -s -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "x-goog-user-project: $P" -H "Content-Type: application/json" "$@"; }

gcloud config set project "$P" -q >/dev/null 2>&1

say "1/5 Turning on Firebase, push and Play APIs"
gcloud services enable firebase.googleapis.com fcm.googleapis.com androidpublisher.googleapis.com iam.googleapis.com orgpolicy.googleapis.com cloudresourcemanager.googleapis.com -q \
  || fail "couldn't turn on the APIs"

say "2/5 Adding Firebase and the Android app"
if ! api "$FB/projects/$P" | grep -q '"projectId"'; then
  api -X POST "$FB/projects/$P:addFirebase" -d '{}' > "$WORK/op.json"
  grep -q '"error"' "$WORK/op.json" && { cat "$WORK/op.json"; fail "Firebase wouldn't attach. Open console.firebase.google.com, Add project, pick 'My Project 48119', accept the terms, then run this again."; }
  for _ in $(seq 1 24); do api "$FB/projects/$P" | grep -q '"projectId"' && break; sleep 5; done
fi
api "$FB/projects/$P" | grep -q '"projectId"' || fail "Firebase is still setting up. Wait a minute and run this again."
APP=$(api "$FB/projects/$P/androidApps" | python3 -c "import sys,json; print(next((a['appId'] for a in json.load(sys.stdin).get('apps',[]) if a.get('packageName')=='app.baget'),''))")
if [ -z "$APP" ]; then
  api -X POST "$FB/projects/$P/androidApps" -d '{"packageName":"app.baget","displayName":"Baget"}' > /dev/null
  for _ in $(seq 1 24); do
    APP=$(api "$FB/projects/$P/androidApps" | python3 -c "import sys,json; print(next((a['appId'] for a in json.load(sys.stdin).get('apps',[]) if a.get('packageName')=='app.baget'),''))")
    [ -n "$APP" ] && break; sleep 5
  done
fi
[ -n "$APP" ] || fail "couldn't register the Android app in Firebase"
api "$FB/projects/-/androidApps/$APP/config" | python3 -c "import sys,json,base64; sys.stdout.write(base64.b64decode(json.load(sys.stdin)['configFileContents']).decode())" > "$WORK/google-services.json"
grep -q '"project_info"' "$WORK/google-services.json" || fail "couldn't download the app's push config"
echo "Android app registered."

say "3/5 Allowing a key in this project only"
ORG=$(gcloud projects get-ancestors "$P" --format='csv[no-heading](id,type)' | awk -F, '$2=="organization"{print $1}')
if [ -n "$ORG" ]; then
  ME=$(gcloud config get-value account 2>/dev/null)
  gcloud organizations add-iam-policy-binding "$ORG" --member="user:$ME" --role=roles/orgpolicy.policyAdmin --condition=None -q >/dev/null \
    || fail "couldn't give you the Organization Policy Administrator role (are you the org's administrator?)"
  # A new role can take a couple of minutes to work, so each policy change is retried.
  for c in iam.disableServiceAccountKeyCreation iam.managed.disableServiceAccountKeyCreation; do
    printf 'name: projects/%s/policies/%s\nspec:\n  rules:\n  - enforce: false\n' "$PN" "$c" > "$WORK/policy.yaml"
    ok=""
    for _ in $(seq 1 10); do
      if gcloud org-policies set-policy "$WORK/policy.yaml" -q > "$WORK/pol.out" 2>&1; then ok=1; break; fi
      grep -qi "not found\|INVALID_ARGUMENT\|does not exist" "$WORK/pol.out" && break
      sleep 20
    done
    if [ -n "$ok" ]; then echo "  $c: off for this project"
    elif grep -qi "not found\|INVALID_ARGUMENT\|does not exist" "$WORK/pol.out"; then echo "  $c: not used here (fine)"
    else cat "$WORK/pol.out"; fail "couldn't turn off $c for this project"; fi
  done
  echo "  Now in effect:"
  for c in iam.disableServiceAccountKeyCreation iam.managed.disableServiceAccountKeyCreation; do
    gcloud org-policies describe "$c" --project="$P" --effective --format='value(spec.rules)' 2>/dev/null | sed "s/^/    $c: /"
  done
fi

say "4/5 Creating the server account and its key"
gcloud iam service-accounts describe "$SA" >/dev/null 2>&1 \
  || gcloud iam service-accounts create baget-server --display-name="Baget server (push and Play checks)" -q >/dev/null \
  || fail "couldn't create the server account"
gcloud projects add-iam-policy-binding "$P" --member="serviceAccount:$SA" --role=roles/firebasecloudmessaging.admin --condition=None -q >/dev/null \
  || fail "couldn't let the server account send pushes"
echo "Waiting for the key policy to take effect (can take a few minutes)..."
for i in $(seq 1 12); do
  gcloud iam service-accounts keys create "$WORK/key.json" --iam-account="$SA" -q >/dev/null 2>&1 && break
  sleep 30
done
if [ ! -s "$WORK/key.json" ]; then
  gcloud iam service-accounts keys create "$WORK/key.json" --iam-account="$SA" -q 2>&1 | tail -5
  fail "Google still blocks the key (message above). Wait 10 minutes and run this again."
fi
echo "Key created."

say "5/5 Saving both to GitHub (sign in once when asked)"
if ! command -v gh >/dev/null 2>&1; then
  mkdir -p "$HOME/bin"
  V=2.62.0
  curl -sL "https://github.com/cli/cli/releases/download/v$V/gh_${V}_linux_amd64.tar.gz" | tar -xz -C "$WORK"
  cp "$WORK/gh_${V}_linux_amd64/bin/gh" "$HOME/bin/gh"; export PATH="$HOME/bin:$PATH"
fi
gh auth status -h github.com >/dev/null 2>&1 || gh auth login -h github.com -p https -w || fail "GitHub sign-in didn't finish"
gh secret set GOOGLE_SERVICE_ACCOUNT -R "$REPO" < "$WORK/key.json" || fail "couldn't save the server key to GitHub"
gh secret set GOOGLE_SERVICES_JSON -R "$REPO" < "$WORK/google-services.json" || fail "couldn't save the push config to GitHub"
gh auth logout -h github.com >/dev/null 2>&1 || true

printf '\n\033[1;32mDONE. Android push is set up. Tell Claude "done".\033[0m\n'
printf 'Server account (for Play Console later): %s\n' "$SA"
