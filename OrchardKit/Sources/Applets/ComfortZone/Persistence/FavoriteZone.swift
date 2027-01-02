import Foundation
import SQLiteData

/// A starred zone, a row of the `favoriteZones` table.
///
/// A row names the home and the zone, not their HomeKit ids, which differ on
/// each device. A zone is a favorite when any row with the home's name and the
/// zone's name, exactly, has no `deletedAt`. One zone can have more than one
/// row, such as after two devices star it, and it is still one favorite.
/// Removing the star sets `deletedAt`. Nothing deletes a row.
@Table("favoriteZones")
struct FavoriteZone: Identifiable, Equatable, Sendable {
  let id: UUID
  var homeName = ""
  var zoneName = ""
  var createdAt: Date
  var updatedAt: Date
  var deletedAt: Date?
}

extension FavoriteZone {
  /// Every row that has no `deletedAt`, of every home: the stars. A zone with
  /// one of these rows is a favorite. The dashboard lists them, so a row that
  /// sync adds stars its zone at once.
  static var live: SelectOf<FavoriteZone> {
    FavoriteZone.where { $0.deletedAt.is(nil) }.order { $0.id }
  }

  /// Every row of the zone `zoneName` in the home `homeName`, deleted ones too.
  /// The names match exactly, with case.
  static func rows(home homeName: String, zone zoneName: String) -> Where<FavoriteZone> {
    FavoriteZone.where { $0.homeName.eq(homeName) && $0.zoneName.eq(zoneName) }
  }

  /// Whether the zone `zoneName` of the home `homeName` is a favorite: one of
  /// its rows has no `deletedAt`.
  static func isFavorite(home homeName: String, zone zoneName: String, in db: Database) throws -> Bool {
    try rows(home: homeName, zone: zoneName).where { $0.deletedAt.is(nil) }.fetchCount(db) > 0
  }

  /// Stars the zone `zoneName` of the home `homeName`. Call it inside one
  /// write transaction, so the look-up and the write cannot interleave with
  /// another write.
  ///
  /// A zone that is a favorite already stays as it is. Otherwise the zone's
  /// newest row by `createdAt` gets no `deletedAt` and a new `updatedAt`. The
  /// id decides between two rows made at the same time. A zone with no row
  /// gets a new one, with the id from `newID`. It is a closure, unlike the id
  /// of `Preset.add`, so a star that restores a row draws no id.
  static func star(
    home homeName: String,
    zone zoneName: String,
    now: Date,
    in db: Database,
    newID: () -> FavoriteZone.ID
  ) throws {
    guard try !isFavorite(home: homeName, zone: zoneName, in: db) else { return }
    let newest = try rows(home: homeName, zone: zoneName)
      .order { ($0.createdAt.desc(), $0.id.desc()) }
      .select(\.id)
      .fetchOne(db)
    guard let newest else {
      try FavoriteZone.insert {
        FavoriteZone(id: newID(), homeName: homeName, zoneName: zoneName, createdAt: now, updatedAt: now)
      }
      .execute(db)
      return
    }
    try FavoriteZone.find(newest).update {
      $0.deletedAt = #bind(nil)
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// Removes the star of the zone `zoneName` of the home `homeName`: every row
  /// of the zone that has no `deletedAt` gets `deletedAt` and `updatedAt`. A
  /// row that was deleted before keeps its dates.
  static func removeStar(home homeName: String, zone zoneName: String, now: Date, in db: Database) throws {
    try rows(home: homeName, zone: zoneName).where { $0.deletedAt.is(nil) }.update {
      $0.deletedAt = #bind(now)
      $0.updatedAt = now
    }
    .execute(db)
  }
}
