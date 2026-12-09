"""Safely reset a local MukandoChain user's password without deleting ledger data.

Run from mukando_backend:
    python reset_password.py USERNAME
"""
import getpass
import sys
import auth


def main():
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python reset_password.py USERNAME")
    username = sys.argv[1]
    password = getpass.getpass("New password (12+ characters): ")
    confirmation = getpass.getpass("Confirm new password: ")
    if password != confirmation:
        raise SystemExit("Passwords do not match")
    try:
        auth.reset_password(username, password)
    except ValueError as error:
        raise SystemExit(str(error)) from error
    print("Password updated. Previous login sessions have been revoked.")


if __name__ == "__main__":
    main()
