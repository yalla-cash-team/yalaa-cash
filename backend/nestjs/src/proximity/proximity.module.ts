import { Module } from "@nestjs/common";
import { DiscoveryModule } from "../discovery/discovery.module";
import {
  AdminProximityController,
  PublicProximityController,
} from "./proximity.controllers";
import { ProximityService } from "./proximity.service";

/// Nearby-store notifications: the activation banner and each store's text.
@Module({
  imports: [DiscoveryModule],
  controllers: [PublicProximityController, AdminProximityController],
  providers: [ProximityService],
})
export class ProximityModule {}
