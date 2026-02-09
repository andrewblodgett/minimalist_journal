import flet as ft
import os
import json
from constants import *
from JournalEntry import JournalEntry
from encryption import read_encrypted_entry

def main(page: ft.Page):
    page.title = "Journal"
    page.bgcolor = BACKGROUND_COLOR
    page.theme_mode = ft.ThemeMode.DARK
    page.padding = ft.Padding.all(50)
    
    # Correct Fullscreen for Flet 0.80.5
    page.window.full_screen = True
    page.window.maximized = True
    
    # Custom Font
    page.fonts = {
        "DM Mono": "https://github.com/google/fonts/raw/main/ofl/dmmono/DMMono-Regular.ttf"
    }
    page.theme = ft.Theme(font_family="DM Mono")
    
    state = {
        "password": ""
    }

    # Reliable SnackBar for minimalist notifications
    def notify(message):
        snack = ft.SnackBar(
            content=ft.Text(message, color=BACKGROUND_COLOR, font_family="DM Mono", weight=ft.FontWeight.BOLD),
            bgcolor=FOREGROUD_COLOR,
            duration=2000,
        )
        page.overlay.append(snack)
        snack.open = True
        page.update()

    def on_keyboard(e: ft.KeyboardEvent):
        # Global escape to close if in password or entries view
        if e.key == "Escape":
            pass

    page.on_keyboard_event = on_keyboard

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
            on_submit=lambda e: verify_password(password_input.value),
            text_style=ft.TextStyle(font_family="DM Mono"),
            cursor_color=FOREGROUD_COLOR,
        )

        def verify_password(val):
            state["password"] = val
            files = [f for f in os.listdir(SOURCE_DIR) if f.endswith(".json")]
            if files:
                try:
                    with open(os.path.join(SOURCE_DIR, files[0]), "r") as f:
                        saved_data = json.load(f)
                        res = read_encrypted_entry(state["password"], saved_data)
                        if res is None:
                            raise Exception("Decryption failed")
                    show_entries_view()
                except Exception:
                    notify("Incorrect Key")
                    password_input.value = ""
                    password_input.focus()
                    page.update()
            else:
                show_entries_view()

        page.add(
            ft.Container(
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
            )
        )
        password_input.focus()
        page.update()

    def show_entries_view():
        page.clean()
        
        entries_list = ft.ListView(
            expand=1, 
            spacing=50, 
            padding=ft.Padding.symmetric(vertical=20, horizontal=100)
        )
        
        def load_entries():
            entries_list.controls.clear()
            if not os.path.exists(SOURCE_DIR):
                os.makedirs(SOURCE_DIR)
                
            files = sorted([f for f in os.listdir(SOURCE_DIR) if f.endswith(".json")], reverse=True)
            for filename in files:
                try:
                    je = JournalEntry(state["password"], filename=filename)
                    raw_content = je.get_entry()
                    display_content = raw_content
                    if "Date: " in raw_content and "\n\n" in raw_content:
                        parts = raw_content.split("\n\n", 1)
                        display_content = parts[1] if len(parts) > 1 else raw_content

                    entries_list.controls.append(
                        ft.Container(
                            content=ft.Column([
                                ft.Text(filename.replace("entry_", "").replace(".json", "").replace("_", " "), 
                                        size=12, color=ft.Colors.GREY_700, font_family="DM Mono"),
                                ft.Text(display_content, size=16, color=FOREGROUD_COLOR, font_family="DM Mono", selectable=True),
                            ]),
                            padding=ft.Padding.symmetric(vertical=10)
                        )
                    )
                except Exception:
                    continue
            if not entries_list.controls:
                entries_list.controls.append(
                    ft.Container(
                        content=ft.Text("Empty space.", color=ft.Colors.GREY_800, italic=True),
                        alignment=ft.Alignment(0, 0),
                        padding=100
                    )
                )
            page.update()

        def add_entry(e):
            show_editor_view()

        page.add(
            ft.Column([
                ft.Row([
                    ft.Text("Journal", size=24, font_family="DM Mono", color=FOREGROUD_COLOR, weight=ft.FontWeight.W_300),
                    ft.IconButton(ft.Icons.ADD, on_click=add_entry, icon_color=FOREGROUD_COLOR, opacity=0.5)
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
                ft.Container(height=40),
                entries_list
            ], expand=True)
        )
        load_entries()
        page.update()

    def show_editor_view():
        page.clean()
        
        je = JournalEntry(state["password"])
        
        date_text = ft.Text(je.get_date(), size=12, color=ft.Colors.GREY_700, font_family="DM Mono")
        loc_text = ft.Text(je.get_location(), size=10, color=ft.Colors.GREY_800, font_family="DM Mono")
        
        content_input = ft.TextField(
            multiline=True,
            expand=True,
            border=ft.InputBorder.NONE,
            cursor_color=FOREGROUD_COLOR,
            text_style=ft.TextStyle(font_family="DM Mono", size=18, color=FOREGROUD_COLOR),
            hint_text="Start typing...",
            hint_style=ft.TextStyle(font_family="DM Mono", color=ft.Colors.GREY_900),
            content_padding=ft.Padding.all(20),
        )

        def save_and_exit(e=None):
            if content_input.value.strip():
                je.edit(content_input.value)
                je.save()
            show_entries_view()

        def cancel(e=None):
            show_entries_view()

        def editor_keys(e: ft.KeyboardEvent):
            if e.ctrl and e.key == "S":
                save_and_exit()
            if e.key == "Escape":
                cancel()
        
        page.on_keyboard_event = editor_keys

        page.add(
            ft.Column([
                ft.Row([
                    ft.IconButton(ft.Icons.CLOSE, on_click=cancel, icon_color=ft.Colors.GREY_700, icon_size=20),
                    ft.TextButton("Save", on_click=save_and_exit, style=ft.ButtonStyle(color=FOREGROUD_COLOR))
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
                ft.Container(
                    content=ft.Column([date_text, loc_text], spacing=2),
                    padding=ft.Padding.only(left=20)
                ),
                content_input
            ], expand=True)
        )
        content_input.focus()
        page.update()

    show_password_view()

if __name__ == "__main__":
    ft.app(target=main)