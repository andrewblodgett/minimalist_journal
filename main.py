import tkinter as tk
from constants import *
from root_window import *


past_entries_labels = []

password_entry = tk.Tk()
password_entry.title("Enter Password")
password_entry.geometry("400x200")
password_entry.config(bg=BACKGROUND_COLOR)
password_entry.update()
HWND = windll.user32.GetParent(password_entry.winfo_id())
windll.dwmapi.DwmSetWindowAttribute(HWND, DWMWA_CAPTION_COLOR, byref(c_int(COLOR_1)), sizeof(c_int))


password_entry_box = tk.Entry(password_entry, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR, font=FONT, border=2, show="?")
password_entry_box.pack(pady=10, padx=100)

def verify_password():
    given_password = password_entry_box.get()
    password_entry.destroy()
    main_reader(given_password)

new_entry_button = tk.Button(password_entry, text="Submit Password", command=verify_password, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR, font=FONT)
new_entry_button.pack(pady=10)

password_entry.mainloop()

