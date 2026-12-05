import Testing
@testable import PullwatchCore

/// De tekstverwerking onder de bereiken, die eerst regexes waren: het gedrag blijft gelijk.
@Suite struct RangeScanningTests {
    @Test(arguments: [
        (">= 1.2", ">=1.2"),
        ("> = 1", ">=1"),
        ("^ 1.2 || ~ 2", "^1.2 || ~2"),
        ("1.2 - 2.3", "1.2 - 2.3"),
        ("<>  3", "<>3"),
        ("=== 1", "===1"),
        (">=1 <2", ">=1 <2"),
        ("~> 1.2", "~>1.2"),
        ("!= 1.0", "!=1.0"),
        ("~=\t1.4", "~=1.4"),
        (">=", ">="),
    ])
    func `Operators lose the spaces after them`(input: String, expected: String) {
        #expect(VersionRange.joiningOperators(input) == expected)
    }

    @Test(arguments: [
        ("1.2 - 2.3", "1.2", "2.3"),
        ("  1 -   2 ", "1", "2"),
        ("a- - b", "a-", "b"),
    ])
    func `A hyphen range splits in two`(input: String, from: String, to: String) {
        let found = VersionRange.hyphen(input)
        #expect(found?.from == from)
        #expect(found?.to == to)
    }

    @Test(arguments: ["1-2", "1 - 2 - 3", ">=1", "1 -", "- 2", "1 – 2", "\n1 - 2"])
    func `Anything else is no hyphen range`(input: String) {
        #expect(VersionRange.hyphen(input) == nil)
    }

    @Test func `An epoch comes before the release`() throws {
        let version = try #require(Version("2!1.0"))
        #expect(version.epoch == 2)
        #expect(version.release == [1, 0])
    }

    @Test func `A dash and a number is a post release in PEP 440`() {
        #expect(Version("1.0-1", implicitPostRelease: true)?.post == 1)
        #expect(Version("1.0-1x", implicitPostRelease: true)?.post == nil)
    }

    @Test(arguments: ["", "x1", "１.0", "!1.0", ".1"])
    func `No digits in front is no version`(input: String) {
        #expect(Version(input) == nil)
    }

    @Test func `A release stops at the first part that is not a number`() throws {
        let version = try #require(Version("1.2.beta"))
        #expect(version.release == [1, 2])
        #expect(Version("1..2")?.release == [1])
    }

    @Test func `A partial version reads numbers and wildcards`() throws {
        let partial = try #require(PartialVersion("v1.2.x-beta"))
        #expect(partial.parts == [1, 2, nil])
        #expect(PartialVersion("1.2.3-beta.1")?.prerelease == "beta.1")
        #expect(PartialVersion("beta") == nil)
    }
}
