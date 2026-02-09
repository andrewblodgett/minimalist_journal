import os
import json
from encryption import encrypt_text

def migrate():
    password = "***REMOVED***"
    input_dir = "saved_entries"
    output_dir = "test_entries"
    
    if not os.path.exists(output_dir):
        os.makedirs(output_dir)
        
    files = [f for f in os.listdir(input_dir) if f.endswith(".txt")]
    
    print(f"Found {len(files)} files to migrate.")
    
    for filename in files:
        input_path = os.path.join(input_dir, filename)
        output_filename = filename.replace(".txt", ".json")
        output_path = os.path.join(output_dir, output_filename)
        
        try:
            with open(input_path, "r", encoding="utf-8") as f:
                content = f.read()
            
            # Encrypt the content
            encrypted_data = encrypt_text(password, content)
            
            if encrypted_data:
                with open(output_path, "w", encoding="utf-8") as f:
                    json.dump(encrypted_data, f)
                print(f"Migrated: {filename} -> {output_filename}")
            else:
                print(f"Failed to encrypt: {filename}")
                
        except Exception as e:
            print(f"Error migrating {filename}: {e}")

if __name__ == "__main__":
    migrate()
