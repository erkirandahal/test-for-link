# sourced by every test: builds a test bundle (only approved.env differs) and the synthetic account tree
T=/home/claude/rc3/v2
SRC=${SRC_OVERRIDE:-$T/bundle}; TB=$T/work/tb; DL=$T/work/dl
export TEST_USER=ndta SHIM_PATH="$T/tests/shim:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export PATH="$T/tests/shim:$PATH"
SAT_NOON=$(/usr/bin/date -u -d '2026-12-05 06:15:00' +%s)     # Saturday 12:00 NPT: outside the session window
WED_NOON=$(/usr/bin/date -u -d '2026-12-02 06:15:00' +%s)     # Wednesday 12:00 NPT: inside the window
export FAKE_NOW=$SAT_NOON
HOMEA=/home/ndta; APP=$HOMEA/site/nepse; BKROOT=$HOMEA/deploy-backups
mk_bundle() {
  rm -rf "$TB"; cp -r "$SRC" "$TB"
  cat > "$TB/approved.env" <<EOT
APPROVED_ACCOUNT=ndta
APPROVED_APP=$APP
APPROVED_BKROOT=$BKROOT
MIN_DRAIN_SECONDS=1
APPROVED_WEB_LIFETIME_SECONDS=1
APPROVED_WEB_MARGIN_SECONDS=1
BASE_SHA=7ab97f451715c4f06fcebbda9459a9406a07116efc56b5f9c0ec65c2f3b14a4f
ISO_SHA=0942c6ec76db1b1ce95d03991dd4910a91cd75fa033f7fc8b6378398f4c8f15f
BASE_TGZ_NAME=nepse-combined-20261130.tar.gz
ISO_TGZ_NAME=nepse-combined-rc3-20261201-iso1.tar.gz
BASE_REL=nepse-combined-20261130
ISO_REL=nepse-combined-rc3-20261201-iso1
EOT
  PLAN_ROOT_SHA=$($T/tests/make_sums.sh "$TB")
}
mk_tree() {   # fresh synthetic production tree owned by ndta: the real baseline release + config.php + .user.ini + runtime data
  rm -rf $HOMEA/site $HOMEA/deploy-backups; runuser -u ndta -- bash -c "
    set -e; mkdir -p $HOMEA/site; tar -xzf $DL/nepse-combined-20261130.tar.gz -C $HOMEA/site --no-same-owner; mv $HOMEA/site/nepse-combined-20261130 $APP
    rm -f $APP/SHA256SUMS
    printf '<?php\n// synthetic test config\ndefine(\"NEPSE_SECRET\",\"CANARY_SECRET_VALUE_123\");\ndefine(\"NEPSE_TOKEN\",\"CANARY_TOKEN_VALUE_456\");\ndefine(\"NEPSE_SETUP\",\"s\");\ndefine(\"ALERT_EMAIL\",\"canary.person@example.invalid\");\ndefine(\"NEPSE_DATA\", __DIR__.\"/data\");\n' > $APP/config.php
    printf 'display_errors=0\n' > $APP/.user.ini; chmod 640 $APP/config.php
    mkdir -p $APP/data/daily
    echo '{}' > $APP/data/prices_cache.json; echo 'deny from all' > $APP/data/.htaccess
    touch $APP/error_log"
  for s in AAA BBB CCC; do printf '{"symbol":"%s","b":[["2026-11-01",100,105,99,104,1000],["2026-11-02",104,108,103,107,1200]]}' $s > $APP/data/daily/$s.json; chown ndta:ndta $APP/data/daily/$s.json; done
  # baseline-all.sha256 lists 20 files incl. SHA256SUMS? (the release's own SHA256SUMS lists the 20 app files)
}
