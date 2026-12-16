import Testing
@testable import Atrium

/// Pure logic behind the seed field (F5, #14): blank means "use the fallback",
/// anything else must be a whole number in UInt32's range or it is rejected —
/// never silently saved as a fallback.
struct ModelParametersSheetTests {
    @Test func resolveSeedUsesFallbackForBlankInput() {
        #expect(ModelParametersSheet.resolveSeed("", fallback: 1234) == 1234)
        #expect(ModelParametersSheet.resolveSeed("   ", fallback: 1234) == 1234)
        #expect(ModelParametersSheet.resolveSeed("\n", fallback: 99) == 99)
    }

    @Test func resolveSeedParsesValidValues() {
        #expect(ModelParametersSheet.resolveSeed("42", fallback: 1234) == 42)
        #expect(ModelParametersSheet.resolveSeed("0", fallback: 1234) == 0)
        #expect(ModelParametersSheet.resolveSeed(" 7 ", fallback: 1234) == 7)
        #expect(ModelParametersSheet.resolveSeed("4294967295", fallback: 1234) == 4294967295) // UInt32.max
    }

    @Test func resolveSeedRejectsInvalidValues() {
        // nil = invalid → the sheet surfaces an error instead of silently saving a fallback.
        #expect(ModelParametersSheet.resolveSeed("abc", fallback: 1234) == nil)
        #expect(ModelParametersSheet.resolveSeed("-1", fallback: 1234) == nil)       // negative
        #expect(ModelParametersSheet.resolveSeed("1.5", fallback: 1234) == nil)      // fractional
        #expect(ModelParametersSheet.resolveSeed("12a", fallback: 1234) == nil)      // mixed
        #expect(ModelParametersSheet.resolveSeed("4294967296", fallback: 1234) == nil) // > UInt32.max
    }
}