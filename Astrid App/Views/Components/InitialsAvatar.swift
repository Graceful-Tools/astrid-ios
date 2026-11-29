//  InitialsAvatar.swift
//  The initials that stand in for a person's photo, drawn one way everywhere (ADEV-426).
//
//  astrid-core DS38 (core 3502619, ADEV-404): initials sit on `Theme.accent` in
//  `Theme.accentText`, the ink a brand pairs with its accent. Ten iPhone/iPad views each drew
//  their own copy with `.white`, so a partner whose accent needs dark ink got white initials
//  anyway, and Account Settings drew accent initials on a 20% accent tint. This is the one view
//  they all use now, as the Mac's `MacAssigneeAvatar` already did.

import SwiftUI

struct InitialsAvatar<S: Shape>: View {
    let initials: String
    var shape: S
    var font: Font

    /// DS38's two colours, named so a test can hold them to the tokens.
    static var fill: Color { Theme.accent }
    static var ink: Color { Theme.accentText }

    var body: some View {
        ZStack {
            shape.fill(Self.fill)
            Text(initials)
                .font(font)
                .foregroundStyle(Self.ink)
        }
    }
}
