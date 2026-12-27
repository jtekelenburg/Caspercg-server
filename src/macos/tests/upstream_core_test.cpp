// SPDX-License-Identifier: GPL-3.0-or-later
#include <common/env.h>
#include <core/consumer/frame_consumer_registry.h>
#include <core/producer/frame_producer_registry.h>
#include <core/producer/cg_proxy.h>
#include <core/video_format.h>
#include <protocol/amcp/AMCPCommandsImpl.h>
#include <protocol/amcp/AMCPProtocolStrategy.h>
#include <protocol/util/AsyncEventServer.h>
#include <protocol/amcp/amcp_command_repository_wrapper.h>
#include <protocol/osc/client.h>
#include <protocol/util/tokenize.h>
#include <boost/asio.hpp>
#include <common/utf.h>
#include <future>
#include <thread>
#include <vector>
#include <iostream>
#include <list>
#include <stdexcept>

int main()
{
    using namespace caspar;
    using namespace caspar::protocol::amcp;
    try {
        auto formats=core::video_format_repository{};
        const auto mode=formats.find(L"1080p6000");
        if(mode.width!=1920 || mode.height!=1080 || mode.time_scale!=60000 ||
           mode.duration!=1000 || mode.audio_cadence!=std::vector<int>{800}) return 1;
        auto channels=spl::make_shared<std::vector<channel_context>>();
        auto repo=std::make_shared<amcp_command_repository>(channels);
        auto io=std::make_shared<boost::asio::io_context>();
        auto context=std::make_shared<amcp_command_static_context>(
            formats,spl::make_shared<core::cg_producer_registry>(),
            spl::make_shared<core::frame_producer_registry>(),
            spl::make_shared<core::frame_consumer_registry>(),repo,
            [](bool){}, "127.0.0.1","8000",std::weak_ptr<accelerator::accelerator_device>{},
            spl::make_shared<protocol::osc::client>(io));
        auto factory=std::make_shared<command_context_factory>(context);
        auto wrapper=std::make_shared<amcp_command_repository_wrapper>(repo,factory);
        register_commands(wrapper); // exactly the existing master command registry
        auto console=spl::make_shared<IO::client_connection<wchar_t>,IO::ConsoleClientInfo>();
        auto execute=[&](const std::wstring& command) {
            std::list<std::wstring> tokens;
            IO::tokenize(command,tokens);
            if(tokens.empty()) throw std::runtime_error("AMCP tokenizer returned nothing");
            auto parsed=repo->parse_command(console,tokens,L"");
            if(!parsed) throw std::runtime_error("AMCP parser rejected existing command");
            return parsed->Execute(channels).get();
        };
        if(execute(L"VERSION")!=L"201 VERSION OK\r\n"+env::version()+L"\r\n") return 2;
        const auto info=execute(L"INFO SERVER");
        if(!info.starts_with(L"201 INFO SERVER OK\r\n") || info.find(L"<start-time>")==std::wstring::npos ||
           info.find(L"<uptime>")==std::wstring::npos) return 3;
        // The real upstream TCP server, framing and command queue, isolated on loopback.
        auto server=std::make_unique<IO::AsyncEventServer>(io,
            create_char_amcp_strategy_factory(L"macOS core test",spl::make_shared_ptr(repo)),
            "127.0.0.1",0);
        const auto port=server->local_port_for_test();
        struct io_worker {
            std::shared_ptr<boost::asio::io_context> io;
            std::thread thread;
            ~io_worker() { io->stop(); if(thread.joinable()) thread.join(); }
        } worker{io,std::thread([io]{
            try { io->run(); }
            catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; io->stop(); }
        })};
        boost::asio::io_context client_io;
        boost::asio::ip::tcp::socket socket(client_io);
        socket.connect({boost::asio::ip::address_v4::loopback(),port});
        const std::string command="VERSION\r\n";
        boost::asio::write(socket,boost::asio::buffer(command));
        const auto expected=caspar::u8(L"201 VERSION OK\r\n"+env::version()+L"\r\n");
        std::string reply(expected.size(),'\0');
        boost::asio::read(socket,boost::asio::buffer(reply));
        socket.close();
        std::promise<void> stopped;
        auto completion=stopped.get_future();
        boost::asio::post(*io,[&]{server.reset(); stopped.set_value();});
        completion.get();
        io->stop();
        worker.thread.join();
        if(reply!=expected) return 4;
        std::cout<<"Upstream video format repository, AMCP VERSION / INFO SERVER and loopback TCP passed\n";
        return 0;
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
