extension PhoneView {
    func withoutAnswers() -> PhoneView {
        var view = self
        view.rows = rows.map(\.withoutAnswers)
        return view
    }
}

extension PhoneView.Row {
    var withoutAnswers: Self {
        var row = self
        switch kind {
        case "approval", "ask", "change":
            break
        case "choose", "idea":
            row.kind = "report"
        case "question" where parts?.isEmpty == false:
            row.parts = []
        case "report" where done == true:
            row.done = nil
        default:
            return self
        }
        row.choices = choices?.filter { $0.value == PhoneView.replyChoice }
        row.footer = CatWords.openThePageAgain
        return row
    }
}
