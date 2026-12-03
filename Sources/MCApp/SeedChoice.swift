/// Which seed the next job uses. `fixed` reads ``AppModel/seedText``; `other` is a ``SeedChoiceOption`` the edition adds
/// (D69), named by its id.
public enum SeedChoice: Sendable, Hashable {
    case random, fixed
    case other(String)
}
