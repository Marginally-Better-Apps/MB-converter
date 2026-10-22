import Testing
@testable import Converter

struct SmokeTests {
    @Test func defaultOutputForImageIsJPEG() {
        #expect(FormatMatrix.defaultOutput(for: .image) == .jpg)
    }
}
