import Foundation

/// Disney World's own pages for dining. Joining a walk-up list happens only in Disney's
/// My Disney Experience app; its walk-up page says so and links the app.
enum DisneyBooking {
    static let walkUp = URL(string: "https://disneyworld.disney.go.com/dining/mobile-dine-walk-up-availability/")!
    static let reserve = URL(string: "https://disneyworld.disney.go.com/dining/")!
}
