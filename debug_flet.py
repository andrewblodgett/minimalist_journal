import flet as ft

def main(page: ft.Page):
    print("Page instance attributes:", dir(page))
    page.window.destroy()

ft.app(target=main)
