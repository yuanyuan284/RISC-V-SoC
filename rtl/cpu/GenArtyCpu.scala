package soc

import spinal.core._
import spinal.lib._
import spinal.lib.cpu.riscv.debug.DebugTransportModuleParameter
import vexriscv.{VexRiscv, VexRiscvConfig, plugin}
import vexriscv.ip.InstructionCacheConfig
import vexriscv.plugin._

object GenArtyCpu extends App {
  val output = if (args.nonEmpty) args(0) else "build/cpu-arty"
  val performance = args.lift(1).contains("performance")
  SpinalConfig(targetDirectory = output, inlineRom = true,
    defaultConfigForClockDomains = ClockDomainConfig(resetKind = spinal.core.SYNC)).generateVerilog {
    val scan = ClockDomain.external("scan", withReset = false)
    val config = VexRiscvConfig(plugins = List(
      new IBusCachedPlugin(resetVector = null, prediction = STATIC,
        memoryTranslatorPortConfig = (), config = InstructionCacheConfig(
          cacheSize = 4096, bytePerLine = 32, wayCount = 1,
          addressWidth = 32, cpuDataWidth = 32, memDataWidth = 32,
          catchIllegalAccess = true, catchAccessFault = true,
          asyncTagMemory = false, twoCycleRam = true)),
      new StaticMemoryTranslatorPlugin(address => address(31 downto 28) === 4 ||
        address(31 downto 24) === 2 || address(31 downto 24) === 12),
      new DBusSimplePlugin(catchAddressMisaligned = true, catchAccessFault = true),
      new DecoderSimplePlugin(catchIllegalInstruction = true),
      new RegFilePlugin(regFileReadyKind = plugin.SYNC, zeroBoot = true),
      new IntAluPlugin,
      new SrcPlugin(separatedAddSub = false, executeInsertion = true),
      new LightShifterPlugin,
      new MulDivIterativePlugin(genMul = true, genDiv = true,
        mulUnrollFactor = 1, divUnrollFactor = 1),
      new HazardSimplePlugin(bypassExecute = performance, bypassMemory = performance,
        bypassWriteBack = performance, bypassWriteBackBuffer = performance,
        pessimisticUseSrc = false, pessimisticWriteRegFile = false,
        pessimisticAddressMatch = false),
      new BranchPlugin(earlyBranch = false, catchAddressMisaligned = true),
      new CsrPlugin(CsrPluginConfig.small(0x20000000L).copy(
        catchIllegalAccess = true, mtvecAccess = CsrAccess.READ_WRITE,
        mscratchGen = true, ecallGen = true, wfiGenAsWait = true,
        mhartid = 0,
        misaAccess = CsrAccess.READ_ONLY, misaExtensionsInit = 0x1100,
        mcycleAccess = if (performance) CsrAccess.READ_WRITE else CsrAccess.NONE,
        withPrivilegedDebug = true, debugTriggers = if (performance) 2 else 1, ebreakGen = true)),
      new EmbeddedRiscvJtag(
        p = DebugTransportModuleParameter(addressWidth = 7, version = 1, idle = 7),
        debugCd = ClockDomain.current.copy(reset = Bool().setName("debugReset")),
        jtagCd = scan, withTap = false, withTunneling = true)
    ))
    val cpu = new VexRiscv(config)
    cpu.setDefinitionName("VexRiscvArty")
    cpu.rework {
      config.plugins.foreach {
        case p: IBusCachedPlugin =>
          p.iBus.setAsDirectionLess()
          master(p.iBus.toWishbone()).setName("iBusWishbone")
        case p: DBusSimplePlugin =>
          p.dBus.setAsDirectionLess()
          master(p.dBus.toWishbone()).setName("dBusWishbone")
        case _ =>
      }
    }
    cpu
  }
}
