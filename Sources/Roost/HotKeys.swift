import Carbon.HIToolbox
import RoostCore

/// System-wide keyboard shortcuts. Carbon hot keys need no extra permission and swallow the key press,
/// so the shortcut does not also reach the app in front.
final class HotKeys {
    private var references: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().actions[id.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Replaces every registered shortcut. Returns the bindings the system refused, which happens when
    /// another app already owns that combination.
    func register(_ bindings: [Binding], perform: @escaping (Binding) -> Void) -> [Binding] {
        for reference in references { UnregisterEventHotKey(reference) }
        references = []
        actions = [:]
        var refused: [Binding] = []
        for (index, binding) in bindings.enumerated() {
            var modifiers: UInt32 = 0
            if binding.modifiers.contains(.command) { modifiers |= UInt32(cmdKey) }
            if binding.modifiers.contains(.option) { modifiers |= UInt32(optionKey) }
            if binding.modifiers.contains(.control) { modifiers |= UInt32(controlKey) }
            if binding.modifiers.contains(.shift) { modifiers |= UInt32(shiftKey) }
            let id = EventHotKeyID(signature: OSType(0x524F5354), id: UInt32(index + 1))
            var reference: EventHotKeyRef?
            if RegisterEventHotKey(binding.keyCode, modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                references.append(reference)
                actions[id.id] = { perform(binding) }
            } else {
                refused.append(binding)
            }
        }
        return refused
    }
}
