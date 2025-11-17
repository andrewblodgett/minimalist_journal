from constants import *
import tkinter as tk
import os
from JournalEntry import JournalEntry

def main_reader(given_password):

    past_entries_labels = []
        
    root = tk.Tk()
    root.title("Journal App")
    root.geometry("1920x1080")
    root.config(bg=BACKGROUND_COLOR)
    root.attributes('-fullscreen', True)

    root.update()
    HWND = windll.user32.GetParent(root.winfo_id())
    windll.dwmapi.DwmSetWindowAttribute(HWND, DWMWA_CAPTION_COLOR, byref(c_int(COLOR_1)), sizeof(c_int))



    def open_new_entry():
        entry= tk.Tk()
        entry.title("New Entry")
        entry.geometry("1000x700")
        entry.config(bg=BACKGROUND_COLOR)

        
        entry.update()
        HWND2 = windll.user32.GetParent(entry.winfo_id())
        windll.dwmapi.DwmSetWindowAttribute(HWND2, DWMWA_CAPTION_COLOR, byref(c_int(COLOR_1)), sizeof(c_int))

        journal_entry = JournalEntry(password="p")

        # Create a label for the journal entry
        journal_entry_header = tk.Label(entry, text=journal_entry.get_date()+"\n"+journal_entry.get_location(), font=FONT, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR)
        journal_entry_header.pack(pady=10)
        # Create a text widget for the journal entry
        journal_entry_box = tk.Text(entry, wrap=tk.WORD, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR, font=FONT, padx=20, pady=20, border=0)
        journal_entry_box.pack(expand=True, fill=tk.BOTH)


        # Create a button to save the journal entry
        def save_entry(arg):
            journal_entry.edit(journal_entry_box.get("1.0", tk.END))
            journal_entry.save()
            load_past_entries()
        entry.bind("<Control-s>", save_entry)

        entry.mainloop()



    new_entry_button = tk.Button(root, text="New Entry", command=open_new_entry, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR, font=FONT)
    new_entry_button.pack(pady=10)


    # Create a canvas to hold the past_entries_frame
    canvas = tk.Canvas(root, bg=BACKGROUND_COLOR, highlightthickness=0)
    canvas.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)

    # Add a scrollbar and link it to the canvas
    scroll_bar = tk.Scrollbar(root, orient=tk.VERTICAL, command=canvas.yview)
    scroll_bar.pack(side=tk.RIGHT, fill=tk.Y)
    canvas.configure(yscrollcommand=scroll_bar.set)

    # Create a frame inside the canvas for the past entries
    past_entries_frame = tk.Frame(canvas, bg=BACKGROUND_COLOR, width=1920)
    past_entries_frame.pack(anchor="center")
    # Add the frame to the canvas
    canvas.create_window((canvas.winfo_width()//2, 0), window=past_entries_frame, anchor="n")

    def center_frame(event):
        canvas.itemconfig(past_entries_frame_id, x=canvas.winfo_width() // 2)
        past_entries_frame.config(width=canvas.winfo_width())  # Dynamically set the frame width

    past_entries_frame_id = canvas.create_window((canvas.winfo_width() // 2, 0), window=past_entries_frame, anchor="n")
    canvas.bind("<Configure>", center_frame)

    # Populate the past_entries_frame with journal entries
    def load_past_entries():
        for e in past_entries_labels:
            e.destroy()
        for filename in os.listdir(SOURCE_DIR):
            je = JournalEntry(given_password, filename=filename)  # Load to ensure decryption works
            with open(f"{SOURCE_DIR}/{filename}", 'r') as file:
                past_entries_labels.insert(0, tk.Message(past_entries_frame, text="___________________________________________________\n"+je.get_entry(), font=FONT, justify="left", width=750, bg=BACKGROUND_COLOR, fg=FOREGROUD_COLOR))
        for e in past_entries_labels:
            e.pack(anchor="center", padx=20, pady=50)

    load_past_entries()

    # Configure the canvas to scroll properly
    def on_frame_configure(event):
        canvas.configure(scrollregion=canvas.bbox("all"))

    past_entries_frame.bind("<Configure>", on_frame_configure)

    # Enable scrolling with the mouse wheel
    def on_mouse_wheel(event):
        canvas.yview_scroll(-1 * int(event.delta / 120), "units")

    canvas.bind_all("<MouseWheel>", on_mouse_wheel)

    def exit_app(event):
        root.quit()
    root.bind("<Control-q>", exit_app)
    root.bind("<Escape>", exit_app)

    def toggle_full_screen(event):
        root.attributes('-fullscreen', not root.attributes('-fullscreen'))
    root.bind("<F11>", toggle_full_screen)

    root.mainloop()