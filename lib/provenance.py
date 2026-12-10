# SPDX-License-Identifier: GPL-3.0-or-later
# Write the provenance manifest of a built package (JSON, on stdout) from PROV_* variables
# set by build-adguardhome-deb.sh. Every published program traces back through it to an
# upstream release, its checksums, the verified signature and the kit commit that built it.
import json, os

e = os.environ.get
manifest = {
    "format": "adguardhome-deb-provenance/1",
    "package": {
        "name": "adguardhome",
        "version": e("PROV_DEB_VERSION"),
        "architecture": e("PROV_DEB_ARCH"),
        "distribution": e("PROV_DIST"),
        "file": e("PROV_DEB"),
        "sha256": e("PROV_DEB_SHA256"),
        "source_date_epoch": int(e("PROV_SOURCE_DATE_EPOCH")),
    },
    "upstream": {
        "release": e("PROV_VERSION"),
        "url": e("PROV_URL") + "/",
        "checksums_txt_sha256": e("PROV_SUMS_SHA"),
        "tarball": {"name": e("PROV_TARBALL"), "sha256": e("PROV_TARBALL_SHA")},
        "program_sha256": e("PROV_PROGRAM_SHA"),
        "checks": ["checksums.txt matches GitHub's asset digest",
                   "tarball matches checksums.txt and GitHub's asset digest"],
        "reviewed_in": "upstream-reviewed/releases",
    },
    "signature": {
        "file": "AdGuardHome.sig",
        "key_fingerprint": e("PROV_KEY_FPR"),
        "key_file": "upstream-reviewed/signing-key.asc",
    },
    "build": {
        "kit_commit": e("PROV_KIT_COMMIT") or None,
        "inputs_sha256": e("PROV_FPR"),
    },
}
print(json.dumps(manifest, indent=2))
