from googleapiclient.discovery import build
from googleapiclient.http import MediaFileUpload
from google.oauth2.credentials import Credentials
from google_auth_oauthlib.flow import InstalledAppFlow
import os

# Authentication – assumes you have a client_secrets.json from Google Cloud Console
SCOPES = ['https://www.googleapis.com/auth/drive.file']
flow = InstalledAppFlow.from_client_secrets_file('client_secret.json', SCOPES)
creds = flow.run_local_server(port=0)  # opens a browser for auth
drive_service = build('drive', 'v3', credentials=creds)

# Ensure main folder exists (or create it)
MAIN_FOLDER_NAME = "DocumentDataset"
folder_id = None
query = f"name='{MAIN_FOLDER_NAME}' and mimeType='application/vnd.google-apps.folder' and trashed=false"
results = drive_service.files().list(q=query, fields="files(id, name)").execute()
files = results.get('files', [])
if files:
    folder_id = files[0]['id']
else:
    file_metadata = {'name': MAIN_FOLDER_NAME, 'mimeType': 'application/vnd.google-apps.folder'}
    folder = drive_service.files().create(body=file_metadata, fields='id').execute()
    folder_id = folder.get('id')
    print(f"Created folder {MAIN_FOLDER_NAME} with ID {folder_id}")

# Subfolder names for each type
doc_types = ["Invoices", "Guarantee Agreements", "Delivery Certificates", "Loan Agreements", "Lease Agreements"]
subfolder_ids = {}

# Create subfolders if not exist
for dtype in doc_types:
    query = f"name='{dtype}' and mimeType='application/vnd.google-apps.folder' and '{folder_id}' in parents and trashed=false"
    results = drive_service.files().list(q=query, fields="files(id, name)").execute()
    files = results.get('files', [])
    if files:
        subfolder_ids[dtype] = files[0]['id']
    else:
        meta = {'name': dtype, 'mimeType': 'application/vnd.google-apps.folder', 'parents': [folder_id]}
        sub = drive_service.files().create(body=meta, fields='id').execute()
        subfolder_ids[dtype] = sub.get('id')
        print(f"Created subfolder {dtype}")

# Now upload files from local directories into each Drive folder
local_base = "/path/to/local/documents"  # this should have subdirs for each type
for dtype, fid in subfolder_ids.items():
    local_dir = os.path.join(local_base, dtype)
    if not os.path.isdir(local_dir):
        continue
    for filename in os.listdir(local_dir):
        filepath = os.path.join(local_dir, filename)
        if os.path.isfile(filepath):
            # Determine MIME type
            if filename.lower().endswith(".pdf"):
                mime_type = "application/pdf"
            elif filename.lower().endswith((".jpg", ".jpeg", ".png")):
                mime_type = "image/jpeg" if filename.lower().endswith((".jpg", ".jpeg")) else "image/png"
            else:
                mime_type = "*/*"  # generic
            media = MediaFileUpload(filepath, mimetype=mime_type, resumable=False)
            file_metadata = {'name': filename, 'parents': [fid]}
            drive_service.files().create(body=file_metadata, media_body=media, fields='id').execute()
            print(f"Uploaded {filename} to {dtype} folder on Drive")
