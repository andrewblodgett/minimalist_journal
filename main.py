import flet as ft
import os
import json
import time
from constants import *
from JournalEntry import JournalEntry
from encryption import read_encrypted_entry

def main(page: ft.Page):
    # --- WINDOW CONFIGURATION ---
    page.title = "Journal"
    page.bgcolor = BACKGROUND_COLOR
    page.theme_mode = ft.ThemeMode.DARK
    page.padding = ft.Padding.all(50)
    
    # Custom Font
    page.fonts = {
        "DM Mono": "https://github.com/google/fonts/raw/main/ofl/dmmono/DMMono-Regular.ttf"
    }
    page.theme = ft.Theme(font_family="DM Mono")
    
    # --- APP STATE ---
    state = {"password": ""}

    # --- MINIMALIST NOTIFICATIONS ---
    def notify(message):
        snack = ft.SnackBar(
            content=ft.Text(message, color=BACKGROUND_COLOR, font_family="DM Mono", weight=ft.FontWeight.BOLD),
            bgcolor=FOREGROUD_COLOR,
            duration=2000,
        )
        page.overlay.append(snack)
        snack.open = True
        page.update()

    # --- VIEWS ---
    def show_password_view():
        page.clean()
        
        password_input = ft.TextField(
            label="Key",
            password=True,
            can_reveal_password=True,
            text_align=ft.TextAlign.CENTER,
            width=300,
            border_color=ft.Colors.GREY_900,
            focused_border_color=FOREGROUD_COLOR,
            color=FOREGROUD_COLOR,
            cursor_color=FOREGROUD_COLOR,
            text_style=ft.TextStyle(font_family="DM Mono"),
            on_submit=lambda e: verify_password(password_input.value),
            autofocus=True,
        )

        def verify_password(val):
            if not val:
                notify("Key required")
                return
                
            state["password"] = val
            files = [f for f in os.listdir(SOURCE_DIR) if f.endswith(".json")]
            
            if files:
                try:
                    with open(os.path.join(SOURCE_DIR, files[0]), "r") as f:
                        saved_data = json.load(f)
                        res = read_encrypted_entry(state["password"], saved_data)
                        if res is None: raise Exception()
                    show_entries_view()
                except:
                    notify("Incorrect Key")
                    password_input.value = ""
                    password_input.focus()
                    page.update()
            else:
                show_entries_view()

        content = ft.Container(
            content=ft.Column(
                [
                    password_input,
                    ft.Container(height=20),
                    ft.TextButton(
                        "Enter",
                        on_click=lambda e: verify_password(password_input.value),
                        style=ft.ButtonStyle(color=FOREGROUD_COLOR)
                    )
                ],
                alignment=ft.MainAxisAlignment.CENTER,
                horizontal_alignment=ft.CrossAxisAlignment.CENTER,
            ),
            expand=True,
            alignment=ft.Alignment(0, 0),
            opacity=0,
            animate_opacity=300,
        )
        
        page.add(content)
        page.update()
        content.opacity = 1
        page.update()

    def show_entries_view():
        page.clean()
        entries_list = ft.ListView(expand=1, spacing=50, padding=ft.Padding.symmetric(vertical=20, horizontal=100))
        
        def load_entries():
            entries_list.controls.clear()
            if not os.path.exists(SOURCE_DIR): os.makedirs(SOURCE_DIR)
            files = sorted([f for f in os.listdir(SOURCE_DIR) if f.endswith(".json")], reverse=True)
            for filename in files:
                try:
                    je = JournalEntry(state["password"], filename=filename)
                    raw_content = je.get_entry()
                    display_content = raw_content
                    if "Date: " in raw_content and "\n\n" in raw_content:
                        display_content = raw_content.split("\n\n", 1)[1]
                    
                    entries_list.controls.append(
                        ft.Container(
                            content=ft.Column([
                                ft.Text(filename.replace("entry_", "").replace(".json", "").replace("_", " "), 
                                        size=12, color=ft.Colors.GREY_700),
                                ft.Text(display_content, size=16, color=FOREGROUD_COLOR),
                            ]),
                            padding=ft.Padding.symmetric(vertical=10),
                            on_click=lambda _, fn=filename: show_editor_view(fn),
                            border_radius=10,
                            ink=True, # Add a subtle hover/click effect
                        )
                    )
                except: continue
            if not entries_list.controls:
                entries_list.controls.append(ft.Container(content=ft.Text("Empty space.", color=ft.Colors.GREY_800, italic=True), alignment=ft.Alignment(0, 0), padding=100))
            page.update()

        main_col = ft.Column([
            ft.Row([
                ft.Text("Journal", size=24, weight=ft.FontWeight.W_300),
                ft.IconButton(ft.Icons.ADD, on_click=lambda _: show_editor_view(), icon_color=FOREGROUD_COLOR, opacity=0.5),
            ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
            ft.Container(height=40),
            entries_list
        ], expand=True, opacity=0, animate_opacity=300)

        page.add(main_col)
        load_entries()
        main_col.opacity = 1
        page.update()

    def show_editor_view(filename=None):
        page.clean()
        je = JournalEntry(state["password"], filename=filename)
        
        # If editing, use the existing content
        initial_text = ""
        if filename:
            raw_content = je.get_entry()
            initial_text = raw_content
            if "Date: " in raw_content and "\n\n" in raw_content:
                initial_text = raw_content.split("\n\n", 1)[1]

        content_input = ft.TextField(
            value=initial_text,
            multiline=True, expand=True, border=ft.InputBorder.NONE,
            cursor_color=FOREGROUD_COLOR, text_style=ft.TextStyle(size=18),
            hint_text="Start typing...", content_padding=ft.Padding.all(20),
            autofocus=True,
        )

        def save_and_exit(e=None):
            if content_input.value.strip():
                je.edit(content_input.value)
                je.save()
            show_entries_view()

        page.on_keyboard_event = lambda e: save_and_exit() if (e.ctrl and e.key == "S") else (show_entries_view() if e.key == "Escape" else None)

        editor_col = ft.Column([
            ft.Row([
                ft.IconButton(ft.Icons.ARROW_BACK, on_click=lambda _: show_entries_view(), icon_color=ft.Colors.GREY_700),
                ft.TextButton("Save", on_click=save_and_exit, style=ft.ButtonStyle(color=FOREGROUD_COLOR))
            ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
            ft.Container(
                content=ft.Column([
                    ft.Text(je.get_date(), size=12, color=ft.Colors.GREY_700), 
                    ft.Text(je.get_location(), size=10, color=ft.Colors.GREY_800)
                ], spacing=2), 
                padding=ft.Padding.only(left=20)
            ),
            content_input
        ], expand=True, opacity=0, animate_opacity=300)

        page.add(editor_col)
        page.update()
        editor_col.opacity = 1
        page.update()

    # --- STARTUP SEQUENCE ---
    show_password_view()
    
    # Finalize window properties after components are mounted
    time.sleep(0.5)
    page.window.full_screen = True
    page.window.frameless = True
    page.window.maximized = True
    page.window.visible = True
    page.update()

if __name__ == "__main__":
    ft.app(target=main)
