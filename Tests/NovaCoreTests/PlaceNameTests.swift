import Foundation
import Testing
import NovaCore

@Test func placeNameDropsARepeatedCityAndProvince() {
    #expect(PlaceName.cleaned("Bursa, Bursa") == "Bursa")
    #expect(PlaceName.cleaned("Bursa Bursa") == "Bursa")
    #expect(PlaceName.cleaned("  BURSA ,bursa ") == "BURSA")
    #expect(PlaceName.cleaned("İstanbul, Istanbul") == "İstanbul")
    #expect(PlaceName.cleaned("Nilüfer, Bursa") == "Nilüfer, Bursa")
    #expect(PlaceName.cleaned("New York") == "New York")
    #expect(PlaceName.cleaned("Kahramanmaraş Onikişubat") == "Kahramanmaraş Onikişubat")
    #expect(PlaceName.cleaned("Bursa") == "Bursa")
}

@Test func prayerPlaceNameIsNeverRepeated() {
    var bursa = PrayerPreferences()
    bursa.city = "Bursa"; bursa.displayName = "Bursa, Bursa"
    #expect(bursa.placeName == "Bursa")
    let section = WidgetSnapshot.PrayerSection(placeName: "Bursa, Bursa", timeZoneIdentifier: "Europe/Istanbul", moments: [])
    #expect(section.placeName == "Bursa")
}
