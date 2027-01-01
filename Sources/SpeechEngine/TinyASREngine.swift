import CTinyASR

public enum TinyASRLibrary {
    /// Version of the linked TinyASR library. Model files must be made for this version or an earlier one.
    public static var version: UInt32 { tinyasr_version() }
}
