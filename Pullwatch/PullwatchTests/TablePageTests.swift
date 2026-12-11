import Testing
@testable import Pullwatch

/// De tabel krijgt een pagina van de rijen, en meer zodra het einde in beeld komt.
@MainActor
struct TablePageTests {
    struct Row: Identifiable, Equatable {
        let id: Int
    }

    let rows = (0..<500).map(Row.init)
    let size = TablePage<Row>.size

    @Test func `Shows the first page`() {
        var page = TablePage<Row>()

        page.show(rows, fromTop: true)

        #expect(page.all.count == 500)
        #expect(page.shown == Array(rows.prefix(size)))
    }

    @Test func `A row near the end loads the next page`() {
        var page = TablePage<Row>()
        page.show(rows, fromTop: true)

        page.rowAppeared(size - 1)

        #expect(page.shown.count == 2 * size)
    }

    @Test func `A row at the top loads nothing`() {
        var page = TablePage<Row>()
        page.show(rows, fromTop: true)

        page.rowAppeared(3)

        #expect(page.shown.count == size)
    }

    @Test func `A changed history keeps what was loaded`() {
        var page = TablePage<Row>()
        page.show(rows, fromTop: true)
        page.rowAppeared(size - 1)

        page.show(rows.dropLast(), fromTop: false)

        #expect(page.shown.count == 2 * size)
        #expect(page.all.count == 499)
    }

    @Test func `Another search starts at the top again`() {
        var page = TablePage<Row>()
        page.show(rows, fromTop: true)
        page.rowAppeared(size - 1)

        page.show(rows, fromTop: true)

        #expect(page.shown.count == size)
    }

    @Test func `The last page stops at the end`() {
        var page = TablePage<Row>()
        page.show(rows, fromTop: true)

        page.rowAppeared(size - 1)
        page.rowAppeared(2 * size - 1)
        page.rowAppeared(499)

        #expect(page.shown == rows)
    }
}
