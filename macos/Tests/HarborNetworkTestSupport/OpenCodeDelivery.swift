import Foundation

public enum OpenCodeDelivery {
    public static func run(root:URL,app:String,path:String,script:URL,socket:String,credential:String,
                           work:UUID,round:Int,ticket:UUID,id:UUID) throws -> Int32 {
        let board="./board"
        let program="""
        #!/bin/sh
        exec "$TEST_APP" board --socket "$TEST_SOCKET" --credential "$TEST_FILE" "$@"
        """
        let helper=root.appendingPathComponent("board")
        try program.write(to:helper,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:helper.path)
        let server=try LoopbackHTTPServer { request in
            guard let body=try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
                  let messages=body["messages"] as? [[String:Any]] else { return .init(status:400) }
            let tools=messages.filter { $0["role"] as? String == "tool" }
            let commands=[
                "\(board) task \(work)",
                "printf '%s\\n' 'def double(n):' '    return n * 2' > arithmetic.py && python3 -c 'from arithmetic import double; assert double(-7) == -14; print(\"TEST_OK\")'",
                "\(board) post --id \(id) --work \(work) --round \(round) --kind deliver --ticket \(ticket) --summary 'double verified' --to work"
            ]
            let step=tools.count
            let output=tools.last?["content"] as? String ?? ""
            let ready=step == 0 || (step == 1 && output.lowercased().contains(ticket.uuidString.lowercased())) ||
                (step == 2 && output.contains("TEST_OK"))
            let call=body["tools"] != nil && ready && step < commands.count
            var delta:[String:Any]=["role":"assistant","content":"Done"]
            if call {
                let input=["command":commands[step],"description":"Check the assigned work"]
                guard let data=try? JSONEncoder().encode(input) else { return .init(status:500) }
                let function=["name":"bash","arguments":String(decoding:data,as:UTF8.self)]
                let invocation:[String:Any]=["index":0,"id":"call_\(step)","type":"function","function":function]
                delta=["role":"assistant","tool_calls":[invocation]]
            }
            var stream=""
            for final in [false,true] {
                var choice:[String:Any]=["index":0,"delta":final ? [:] : delta]
                if final { choice["finish_reason"]=call ? "tool_calls" : "stop" }
                let chunk:[String:Any]=["object":"chat.completion.chunk","id":"fixture","created":1234567890,"model":"model","choices":[choice]]
                guard let data=try? JSONSerialization.data(withJSONObject:chunk) else { return .init(status:500) }
                stream+="data: "+String(decoding:data,as:UTF8.self)+"\n\n"
            }
            return .init(headers:["Content-Type":"text/event-stream"],body:Data((stream+"data: [DONE]\n\n").utf8))
        }
        defer { server.stop() }
        let config="""
        {"enabled_providers":["fixture"],"provider":{"fixture":{"npm":"@ai-sdk/openai-compatible","name":"Fixture","options":{"baseURL":"\(server.baseURL)/v1","apiKey":"local-fixture"},"models":{"model":{"name":"model"}}}}}
        """
        let child=Process()
        child.currentDirectoryURL=root
        child.environment=["HOME":root.path,"PATH":path,"TEST_APP":app,"TEST_SOCKET":socket,"TEST_FILE":credential,
                           "OPENCODE_DISABLE_MODELS_FETCH":"true","OPENCODE_DISABLE_AUTOUPDATE":"true","OPENCODE_CONFIG_CONTENT":config]
        child.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        child.arguments=["-I",script.path,"opencode",work.uuidString,ticket.uuidString,board,
                         "--","--model","fixture/model","Read the ticket, implement double, verify and deliver."]
        child.standardInput=FileHandle.nullDevice
        child.standardOutput=FileHandle.nullDevice
        try child.run()
        child.waitUntilExit()
        return child.terminationStatus
    }
}
