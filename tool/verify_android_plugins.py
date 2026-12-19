"""Fail a release if the plugin registrant or its required Android plugins were stripped."""
import re
import sys
import zipfile
from pathlib import Path

REQUIRED = (
    b'Lio/flutter/plugins/GeneratedPluginRegistrant;',
    b'DeviceInfoPlusPlugin',
    b'PackageInfoPlugin',
    b'PathProviderPlugin',
    b'SharedPreferencesPlugin',
    b'ConnectivityPlugin',
)


def verify(path):
    with zipfile.ZipFile(path) as apk:
        dex = [apk.read(name) for name in apk.namelist()
               if re.fullmatch(r'classes\d*\.dex', name)]
        if not dex or not all(blob.startswith(b'dex\n') for blob in dex):
            raise ValueError('No valid Android DEX files')
        missing = [key.decode() for key in REQUIRED
                   if all(key not in blob for blob in dex)]
        if missing:
            raise ValueError('Missing release plugin registrations: ' + ', '.join(missing))


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit('Pass one or more APKs to verify')
    for name in sys.argv[1:]:
        try:
            verify(Path(name))
        except (OSError, ValueError, zipfile.BadZipFile) as exc:
            sys.exit(str(exc))
        print(Path(name).name, 'Android plugin checks passed')
