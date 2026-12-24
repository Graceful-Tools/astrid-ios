//  TaskDetailWarmUp.swift
//  The first task opened after a launch is as quick as the next one (ADEV-1218).
//
//  The first details page a launch draws takes about 300 ms longer than any after it, in an optimised
//  build too, and the push cannot start until it is drawn: the tapped list stood still for almost
//  half a second. No one part of the page is to blame. So the page is built once, off screen, while
//  the list is at rest.
//
//  It is measured, never shown: with no window it never appears, so its `.task` and `onAppear` do not
//  run and nothing is fetched, posted or saved. (Laying it out without a window builds nothing, and
//  a hidden window makes it appear.)

#if os(iOS)
import SwiftUI

@MainActor
enum TaskDetailWarmUp {
    private(set) static var isDone = false

    /// Build the page for `task`, once a launch, when no finger is scrolling: the main thread is busy
    /// for as long as the first open used to wait.
    static func once(with task: Task) {
        guard !isDone else { return }
        isDone = true
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated { _ = build(task, fitting: UIScreen.main.bounds.size) }
        }
    }

    /// The page needs to be handed what the app's root hands it: a view that misses an environment
    /// object crashes here (TaskDetailWarmUpTests).
    static func build(_ task: Task, fitting size: CGSize) -> CGSize {
        measure(TaskDetailViewNew(task: task).environmentObject(AuthManager.shared), fitting: size)
    }

    /// Builds all of `page` without it ever appearing.
    static func measure(_ page: some View, fitting size: CGSize) -> CGSize {
        UIHostingController(rootView: page).sizeThatFits(in: size)
    }
}

extension View {
    /// Build the details page once `task`, any task on screen, has been there for a moment; nil while
    /// there is none, or while details are already open.
    func warmsTaskDetails(with task: Task?) -> some View {
        self.task(id: task?.id) {
            guard let task, !TaskDetailWarmUp.isDone else { return }
            try? await _Concurrency.Task.sleep(for: .seconds(1))
            guard !_Concurrency.Task.isCancelled else { return }
            TaskDetailWarmUp.once(with: task)
        }
    }
}
#endif
