"""Entry point used by `flet build` for the desktop bundle and the phone app.

On the desktop, `journal` (see journal/cli.py) is the usual way in; this file only
exists because Flet's packager looks for src/main.py.
"""

from journal.config import load_config
from journal.ui.app import run

if __name__ == "__main__":
    config = load_config()
    run(config.vault_root, config)
