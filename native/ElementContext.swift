// Freefall secure-field rule used by screen ink. See docs/licenses/Freefall-MIT.
enum ElementContext {
    /// A password field: never read, and nothing under it either.
    public static func isSecure(role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }
}
