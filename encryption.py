import os
import base64
from cryptography.fernet import Fernet, InvalidToken
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

# Encryption stufffff
def derive_key(password: bytes, salt: bytes) -> bytes:
    kdf = PBKDF2HMAC(
        algorithm=hashes.SHA256(),
        length=32,
        salt=salt,
        iterations=50000,
    )
    return base64.urlsafe_b64encode(kdf.derive(password))

def encrypt_text(password, entry) -> dict | None:
    try:
        salt = os.urandom(16)
        key = derive_key(password.encode(), salt)
        
        f = Fernet(key)
        encrypted_data = f.encrypt(entry.encode())
        
        # 1. Create the dictionary
        data_to_save = {
            'salt': salt.hex(),
            'data': encrypted_data.decode()
        }
        return data_to_save

    except Exception as e:
        print(e)


def read_encrypted_entry(password: str, saved_data) -> str | None:
    try:
        salt_hex = saved_data['salt']
        encrypted_data = saved_data['data']
        salt = bytes.fromhex(salt_hex)
        key = derive_key(password.encode(), salt)
        f = Fernet(key)
        decrypted_data = f.decrypt(encrypted_data.encode())
        return decrypted_data.decode()
    except FileNotFoundError:
        print("Error: File not found.")
        return None
    except InvalidToken:
        raise Exception("Decryption failed! Wrong password or corrupted data.")
    except Exception as e:
        print(f"An error occurred: {e}")
        return None
    
# import os
# entries = os.listdir("unencrypted")
# for entryname in entries:
#     with open(entryname, "r") as entry:
#         encrypt_text("",entry.read())