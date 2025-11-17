from geopy.geocoders import Nominatim
from constants import *
import geocoder
import datetime
import json
from encryption import *

class JournalEntry:
    _entry_number = 0

    def __init__(self, password, filename = None):
        self._entry = ""
        self._location = self._set_address()
        self._date = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        self._password = password
        if filename:
            with open(f"{SOURCE_DIR}/{filename}", "r") as file:
                saved_data = json.load(file)
                decrypted_entry = read_encrypted_entry(self._password, saved_data)
                if decrypted_entry is not None:
                    self._entry = decrypted_entry
        JournalEntry._entry_number += 1


    # Public interface methods
    def edit(self, new_entry):
        """
        Edits the journal entry.

        Args:
            new_entry (str): The new content for the journal entry.
        """
        self._entry = new_entry

    def get_entry(self):
        """
        Returns the journal entry.

        Returns:
            str: The journal entry.
        """
        return self._entry
    
    def get_location(self):
        """
        Returns the location of the journal entry.

        Returns:
            str: The location of the journal entry.
        """
        loc = ""
        l = self._location.split(", ")
        for i in range(len(l)):
            if i == 2 or i ==3:
                loc += l[i] + ", "
            elif i == 5:
                loc += l[i]
        return loc
    
    def get_date(self):
        """
        Returns the date of the journal entry.

        Returns:
            str: The date of the journal entry.
        """
        return self._date

    def save(self):
        """
        Saves the journal entry to a file.

        The file is named with the current date and time.
        """
        filename = f"{SOURCE_DIR}/entry_{self._date[0:10]}_{self._date[11:13]}-{self._date[14:16]}.json"
        with open(filename, "w") as file:
            encrypted_data = encrypt_text(self._password, str(self))
            json.dump(encrypted_data, file)


    # Dunder methods
    def __str__(self):
        """
        Prints the journal entry along with the date and location.
        """

        return f"Date: {self._date}\nLocation: {self._location}\n\n{self._entry}"


    # Private methods
    def _set_address(self):
        """
        Retrieves the address of the user's current location based on their public IP address.

        This method uses the `geocoder` library to determine the latitude and longitude
        of the user's location and the `geopy` library to reverse geocode these coordinates
        into a human-readable address.

        Returns:
            str: The address of the user's current location.
        """
        try:
            g = geocoder.ip("me")
            latitude, longitude = g.latlng

            # Get location details
            geolocator = Nominatim(user_agent="journal_app")
            location = geolocator.reverse((latitude, longitude))
            return location.address # type: ignore
        except:
            return "Unknown - no internet connection"