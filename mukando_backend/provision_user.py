"""Create a local user without storing credentials in source control.

Run: python provision_user.py USERNAME ROLE [MEMBER_ID]
You will be prompted for a password (minimum 12 characters).
Roles: admin, treasurer, member. Member accounts require MEMBER_ID.
"""
import getpass
import sys
import auth


def main():
    if len(sys.argv) not in (3, 4):
        raise SystemExit("Usage: python provision_user.py USERNAME ROLE [MEMBER_ID]")
    username, role = sys.argv[1:3]
    member_id = sys.argv[3] if len(sys.argv) == 4 else None
    password = getpass.getpass("Password (12+ chars): ")
    confirmation = getpass.getpass("Confirm password: ")
    if password != confirmation:
        raise SystemExit("Passwords do not match")
    auth.provision(username, password, role, member_id)
    print("Created account:", username, "role:", role)


if __name__ == "__main__":
    main()
