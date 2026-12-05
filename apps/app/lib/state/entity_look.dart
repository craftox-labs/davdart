/// How a workspace or project looks: its stable [id] (the default colour is
/// derived from it), an optional palette colour key and an optional icon
/// name. No colour means the id's default colour; no icon means the initial.
class EntityLook {
  const EntityLook(this.id, {this.colour, this.icon});

  /// The workspace id or project uid.
  final String id;

  /// A palette key (`teal`), or null for the default colour.
  final String? colour;

  /// An icon name from the shared icon set, or null for the initial.
  final String? icon;

  @override
  bool operator ==(Object other) =>
      other is EntityLook &&
      other.id == id &&
      other.colour == colour &&
      other.icon == icon;

  @override
  int get hashCode => Object.hash(id, colour, icon);
}
