import CoreXLSX
import Foundation

enum XLSXImportError: Error, Equatable, LocalizedError {
    case notAnExcelFile
    case noSheets
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notAnExcelFile: return "Dosya geçerli bir Excel (.xlsx) dosyası değil."
        case .noSheets: return "Excel dosyasında sayfa bulunamadı."
        case .unreadable(let detail): return "Excel dosyası okunamadı: \(detail)"
        }
    }
}

/// Excel (.xlsx) müşteri listesini düz satır/sütun metnine çevirir (CSV ayrıştırıcının ürettiğiyle aynı biçim).
/// - Dosyada "Müşteriler" adlı sayfa varsa yalnızca o okunur (büyük/küçük harf ve Türkçe karakter duyarsız);
///   yoksa ilk sayfa okunur.
/// - Her hücre METİN olarak alınır: paylaşılan/satır içi metinler olduğu gibi (telefondaki baştaki 0 kaybolmaz),
///   sayılar ondalıksız yazılır ("5551234567", "12.5").
/// - Tamamen boş satırlar atlanır; satırlar en geniş satıra göre doldurulmaz (eksik hücreler boş metin olur, sütun
///   konumları korunur).
enum XLSXReader {
    static let preferredSheetName = "Müşteriler"

    struct Sheet: Equatable {
        var name: String?
        var rows: [[String]]
    }

    static func read(_ data: Data) throws -> Sheet {
        let file: XLSXFile
        do {
            file = try XLSXFile(data: data)
        } catch {
            throw XLSXImportError.notAnExcelFile
        }

        do {
            let shared = try file.parseSharedStrings()
            var sheets: [(name: String?, path: String)] = []
            for workbook in try file.parseWorkbooks() {
                sheets += try file.parseWorksheetPathsAndNames(workbook: workbook)
            }
            guard !sheets.isEmpty else { throw XLSXImportError.noSheets }

            let wanted = ColumnMapper.key(preferredSheetName)
            let chosen = sheets.first { ColumnMapper.key($0.name ?? "") == wanted } ?? sheets[0]
            let worksheet = try file.parseWorksheet(at: chosen.path)
            return Sheet(name: chosen.name, rows: rows(of: worksheet, shared: shared))
        } catch let error as XLSXImportError {
            throw error
        } catch {
            throw XLSXImportError.unreadable(error.localizedDescription)
        }
    }

    // MARK: - Hücreler

    static func rows(of worksheet: Worksheet, shared: SharedStrings?) -> [[String]] {
        var result: [[String]] = []
        for row in worksheet.data?.rows ?? [] {
            var values: [Int: String] = [:]
            for cell in row.cells {
                guard let column = columnIndex(cell.reference.column.value) else { continue }
                values[column] = text(of: cell, shared: shared)
            }
            guard let last = values.keys.max() else { continue }
            let line = (0...last).map { values[$0] ?? "" }
            if line.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { continue }
            result.append(line)
        }
        return result
    }

    static func text(of cell: Cell, shared: SharedStrings?) -> String {
        if cell.type == .sharedString, let shared, let index = cell.value.flatMap({ Int($0) }),
           shared.items.indices.contains(index) {
            let item = shared.items[index]
            // Biçimli (zengin) metinde düz `text` boştur; parçalar birleştirilir.
            return item.text ?? item.richText.compactMap(\.text).joined()
        }
        if let inline = cell.inlineString?.text { return inline }
        guard let value = cell.value else { return "" }
        if cell.type == .bool { return value == "1" ? "Evet" : "Hayır" }
        if cell.type == .number || cell.type == nil { return numberText(value) }
        return value
    }

    /// "5551234567" → aynen; "5551234567.0" / "5.551234567E9" → "5551234567"; "12.5" → "12.5"; sayı değilse olduğu gibi.
    static func numberText(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard let number = Double(trimmed), number.isFinite else { return value }
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return trimmed
    }

    /// "A" → 0, "B" → 1, "AA" → 26.
    static func columnIndex(_ letters: String) -> Int? {
        guard !letters.isEmpty else { return nil }
        var result = 0
        for scalar in letters.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            result = result * 26 + Int(scalar.value - 64)
        }
        return result - 1
    }
}
