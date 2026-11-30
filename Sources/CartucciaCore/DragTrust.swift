import Foundation

/// Gli appunti di trascinamento di macOS conservano l'ULTIMO trascinamento: leggerli quando quello in corso non li ha
/// scritti consegna i file sbagliati. Si accettano solo se sono cambiati dopo la pressione del mouse che ha iniziato
/// questo trascinamento. Lo stesso vale per gli elementi di Cartuccia: una pressione fuori dall'app li annulla.
public struct DragTrust: Sendable {
    private var atPress: Int
    private var internalIDs: String?
    private var internalChange: Int?

    public init(changeCount: Int) { atPress = changeCount }

    /// Pressione del mouse, dentro o fuori da Cartuccia: comincia (forse) un trascinamento nuovo.
    public mutating func press(changeCount: Int) {
        atPress = changeCount
        internalIDs = nil
        internalChange = nil
    }

    /// Gli appunti contengono davvero il trascinamento in corso?
    public func isFresh(_ changeCount: Int) -> Bool { changeCount != atPress }

    /// L'ultimo trascinamento è partito da Cartuccia (anche se gli appunti non sono ancora annotati).
    public var startedHere: Bool { internalIDs != nil }

    /// Trascinamento partito da Cartuccia.
    public mutating func beginInternal(_ ids: String) { internalIDs = ids; internalChange = nil }
    /// macOS ha scritto gli appunti del trascinamento partito da Cartuccia.
    public mutating func noteInternal(_ ids: String, changeCount: Int) {
        if internalIDs == ids, isFresh(changeCount) { internalChange = changeCount }
    }
    public func internalDrag(_ changeCount: Int) -> String? {
        guard let internalIDs, internalChange == changeCount, isFresh(changeCount) else { return nil }
        return internalIDs
    }
}
