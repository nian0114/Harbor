import Foundation
import Darwin

public enum ProcessMemorySample {
    /// Current process only; phys_footprint is macOS's charged physical memory.
    /// RSS is reported separately and is never substituted for footprint.
    public static func read() -> [String: UInt64] {
        var result: [String: UInt64] = [:]
        var basic = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:basic)/MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to:&basic) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)
            }
        }
        if status == KERN_SUCCESS { result["rssBytes"] = basic.resident_size }
        var vm = task_vm_info_data_t()
        count = mach_msg_type_number_t(MemoryLayout.size(ofValue:vm)/MemoryLayout<natural_t>.size)
        let vmStatus = withUnsafeMutablePointer(to:&vm) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        if vmStatus == KERN_SUCCESS { result["physicalFootprintBytes"] = vm.phys_footprint }
        return result
    }
}
